require "mutex"
require "json-rpc"
require "llm-tool"
require "./version"
require "./types"
require "./protocol"
require "./protocol_extended"

module MCP
  # Full-spec Model Context Protocol (MCP) JSON-RPC 2.0 server built on
  # `JSON::RPC::Connection`, `JSON::RPC::Server`, and `LLM::ToolRegistry`.
  #
  # Supports tools, resources, resource templates & subscriptions, prompts,
  # completions, logging, progress/cancellation notifications, and bidirectional
  # server → client calls (`roots/list`, `sampling/createMessage`, `elicitation/create`)
  # over stdio, any `JSON::RPC::Transport`, or HTTP.
  class Server
    alias CompletionHandler = Proc(Protocol::CompleteParams, Protocol::CompleteResult)
    alias CancelledHandler = Proc(Protocol::CancelledParams, Nil)

    getter server_info : ServerInfo
    getter protocol_version : String
    getter rpc_server : JSON::RPC::Server
    getter tool_registry : LLM::ToolRegistry
    getter log_level : LogLevel = LogLevel::Info
    getter active_connection : JSON::RPC::Connection? = nil

    @resources = {} of String => Resource
    @resource_order = [] of String
    @resource_templates = {} of String => ResourceTemplate
    @resource_template_order = [] of String
    @prompts = {} of String => Prompt
    @prompt_order = [] of String
    @subscriptions = Set(String).new
    @subscriptions_mutex = Mutex.new
    @completion_handler : CompletionHandler? = nil
    @cancelled_handlers = [] of CancelledHandler

    def initialize(
      name : String,
      version : String = "0.1.0",
      instructions : String? = nil,
      @protocol_version : String = PROTOCOL_VERSION,
      auto_register_tools : Bool = true,
      tool_registry : LLM::ToolRegistry? = nil,
    )
      @server_info = ServerInfo.new(name, version, instructions)
      @tool_registry = tool_registry || LLM::ToolRegistry.new(auto_register: auto_register_tools)
      @rpc_server = JSON::RPC::Server.new
      register_protocol_handlers
    end

    def initialize(
      @server_info : ServerInfo,
      @protocol_version : String = PROTOCOL_VERSION,
      auto_register_tools : Bool = true,
      tool_registry : LLM::ToolRegistry? = nil,
    )
      @tool_registry = tool_registry || LLM::ToolRegistry.new(auto_register: auto_register_tools)
      @rpc_server = JSON::RPC::Server.new
      register_protocol_handlers
    end

    # --- Tools ---

    def register_tool(tool : LLM::Tool) : self
      @tool_registry.register(tool)
      self
    end

    def register_tool(tool_class : T.class) : self forall T
      @tool_registry.register(tool_class)
      self
    end

    def tool(
      name : String,
      description : String,
      input_schema : String = %({"type":"object","properties":{},"additionalProperties":false}),
      &block : Hash(String, JSON::Any) -> ToolResult | LLM::ToolResult | String
    ) : self
      @tool_registry.add(name, description, input_schema) do |args|
        res = block.call(args)
        case res
        when ToolResult
          text = res.content.compact_map(&.text).join("\n")
          LLM::ToolResult.new(text, is_error: res.is_error?)
        when LLM::ToolResult
          res
        else
          LLM::ToolResult.text(res)
        end
      end
      self
    end

    def tools : Array(LLM::Tool)
      @tool_registry.tools
    end

    # --- Resources & Resource Templates ---

    def register_resource(resource : Resource) : self
      @resource_order << resource.uri unless @resources.has_key?(resource.uri)
      @resources[resource.uri] = resource
      self
    end

    def resource(
      uri : String,
      name : String,
      description : String? = nil,
      mime_type : String? = nil,
      binary : Bool = false,
      &block : -> String
    ) : self
      register_resource(Resource.new(uri, name, description, mime_type, binary: binary, &block))
    end

    def resources : Array(Resource)
      @resource_order.compact_map { |uri| @resources[uri]? }
    end

    def register_resource_template(template : ResourceTemplate) : self
      @resource_template_order << template.uri_template unless @resource_templates.has_key?(template.uri_template)
      @resource_templates[template.uri_template] = template
      self
    end

    def resource_template(
      uri_template : String,
      name : String,
      description : String? = nil,
      mime_type : String? = nil,
      binary : Bool = false,
      &block : String -> String
    ) : self
      register_resource_template(ResourceTemplate.new(uri_template, name, description, mime_type, binary: binary, &block))
    end

    def resource_templates : Array(ResourceTemplate)
      @resource_template_order.compact_map { |tpl| @resource_templates[tpl]? }
    end

    def subscribed?(uri : String) : Bool
      @subscriptions_mutex.synchronize { @subscriptions.includes?(uri) }
    end

    # --- Prompts ---

    def register_prompt(prompt : Prompt) : self
      @prompt_order << prompt.name unless @prompts.has_key?(prompt.name)
      @prompts[prompt.name] = prompt
      self
    end

    def prompt(
      name : String,
      description : String? = nil,
      arguments : Array(PromptArgument) = [] of PromptArgument,
      &block : Hash(String, String) -> PromptResult
    ) : self
      register_prompt(Prompt.new(name, description, arguments, &block))
    end

    def prompts : Array(Prompt)
      @prompt_order.compact_map { |prompt_name| @prompts[prompt_name]? }
    end

    # --- Completions & Cancellation ---

    def on_complete(&block : Protocol::CompleteParams -> Protocol::CompleteResult) : self
      @completion_handler = block
      self
    end

    def on_cancelled(&block : Protocol::CancelledParams -> Nil) : self
      @cancelled_handlers << block
      self
    end

    # --- Server -> Client Notifications & Reverse Requests ---

    def notify_tools_list_changed : Nil
      @active_connection.try(&.notify(Protocol::TOOLS_LIST_CHANGED, nil))
    end

    def notify_resources_list_changed : Nil
      @active_connection.try(&.notify(Protocol::RESOURCES_LIST_CHANGED, nil))
    end

    def notify_prompts_list_changed : Nil
      @active_connection.try(&.notify(Protocol::PROMPTS_LIST_CHANGED, nil))
    end

    def notify_resource_updated(uri : String, *, force : Bool = false) : Nil
      return unless force || subscribed?(uri)
      @active_connection.try(&.notify(Protocol::RESOURCE_UPDATED, Protocol::ResourceUpdatedParams.new(uri)))
    end

    def send_log(level : LogLevel, data : JSON::Any | String, *, logger : String? = nil) : Nil
      return if level.value < @log_level.value
      payload = data.is_a?(JSON::Any) ? data : JSON::Any.new(data)
      @active_connection.try(&.notify(Protocol::LOG_MESSAGE, Protocol::LogMessageParams.new(level.to_wire, payload, logger)))
    end

    def send_progress(
      token : String | Int64,
      progress : Float64,
      *,
      total : Float64? = nil,
      message : String? = nil,
    ) : Nil
      @active_connection.try(&.notify(Protocol::PROGRESS, Protocol::ProgressParams.new(token, progress, total, message)))
    end

    def list_roots(*, timeout : Time::Span? = nil) : Array(Protocol::Root)
      conn = require_connection("roots/list")
      conn.call(Protocol::ROOTS_LIST, nil, timeout: timeout).roots
    end

    def create_message(params : Protocol::CreateMessageParams, *, timeout : Time::Span? = nil) : Protocol::CreateMessageResult
      conn = require_connection("sampling/createMessage")
      conn.call(Protocol::SAMPLING_CREATE_MESSAGE, params, timeout: timeout)
    end

    def elicit(params : Protocol::ElicitParams, *, timeout : Time::Span? = nil) : Protocol::ElicitResult
      conn = require_connection("elicitation/create")
      conn.call(Protocol::ELICITATION_CREATE, params, timeout: timeout)
    end

    # --- Serving ---

    # Serves MCP JSON-RPC 2.0 traffic over any `JSON::RPC::Transport` using a
    # bidirectional `JSON::RPC::Connection` (enabling server notifications and reverse RPCs).
    def serve(transport : JSON::RPC::Transport) : Nil
      conn = JSON::RPC::Connection.new(transport, router: @rpc_server.router)
      @active_connection = conn
      begin
        conn.run
      ensure
        @active_connection = nil
        transport.close
      end
    end

    # Serves MCP JSON-RPC 2.0 requests over newline-delimited `IO` streams (defaults to stdio).
    def run_stdio(input : IO = STDIN, output : IO = STDOUT) : Nil
      transport = JSON::RPC::Transports::Line.new(input, output)
      if input.is_a?(IO::Memory)
        @rpc_server.serve(transport)
      else
        serve(transport)
      end
    end

    # Handles a single raw JSON-RPC 2.0 payload string and returns the JSON response (or `nil` for notifications).
    def handle_json_line(raw : String) : String?
      @rpc_server.handle_json(raw)
    end

    # Returns an `HTTP::Handler` exposing this MCP server over HTTP POST.
    def http_handler(path : String? = nil) : JSON::RPC::HTTPHandler
      JSON::RPC::HTTPHandler.new(@rpc_server, path: path)
    end

    private def require_connection(method_name : String) : JSON::RPC::Connection
      @active_connection || raise Error.new("No active bidirectional MCP connection for '#{method_name}'")
    end

    private def register_protocol_handlers : Nil
      @rpc_server.handle(Protocol::INITIALIZE) { |params| build_initialize_result(params) }
      @rpc_server.on(Protocol::INITIALIZED) { |_params| nil }
      @rpc_server.handle(Protocol::PING) { |_params| Protocol::EmptyResult.new }
      @rpc_server.handle(Protocol::TOOLS_LIST) { |_params| build_tools_list }
      @rpc_server.handle(Protocol::TOOLS_CALL) { |params| call_tool(params) }
      @rpc_server.handle(Protocol::RESOURCES_LIST) { |_params| build_resources_list }
      @rpc_server.handle(Protocol::RESOURCES_TEMPLATES_LIST) { |_params| build_resource_templates_list }
      @rpc_server.handle(Protocol::RESOURCES_READ) { |params| read_resource(params) }
      @rpc_server.handle(Protocol::RESOURCES_SUBSCRIBE) { |params| subscribe_resource(params) }
      @rpc_server.handle(Protocol::RESOURCES_UNSUBSCRIBE) { |params| unsubscribe_resource(params) }
      @rpc_server.handle(Protocol::PROMPTS_LIST) { |_params| build_prompts_list }
      @rpc_server.handle(Protocol::PROMPTS_GET) { |params| get_prompt(params) }
      @rpc_server.handle(Protocol::COMPLETE) { |params| handle_complete(params) }
      @rpc_server.handle(Protocol::LOGGING_SET_LEVEL) { |params| set_logging_level(params) }
      @rpc_server.on(Protocol::CANCELLED) { |params| @cancelled_handlers.each(&.call(params)) }
    end

    private def build_initialize_result(params : Protocol::InitializeParams?) : Protocol::InitializeResult
      negotiated = negotiate_protocol_version(params.try(&.protocol_version))

      has_resources = !@resources.empty? || !@resource_templates.empty?
      res_cap = has_resources ? Protocol::ResourcesCapability.new(subscribe: true, list_changed: true) : nil
      prompts_cap = @prompts.empty? ? nil : Protocol::PromptsCapability.new(list_changed: true)
      comp_cap = @completion_handler ? JSON.parse("{}") : nil

      capabilities = Protocol::ServerCapabilities.new(
        tools: Protocol::ToolsCapability.new(list_changed: true),
        resources: res_cap,
        prompts: prompts_cap,
        logging: JSON.parse("{}"),
        completions: comp_cap
      )

      instr = @server_info.instructions
      non_empty_instr = (instr && !instr.empty?) ? instr : nil

      Protocol::InitializeResult.new(
        protocol_version: negotiated,
        capabilities: capabilities,
        server_info: @server_info,
        instructions: non_empty_instr
      )
    end

    private def negotiate_protocol_version(requested : String?) : String
      if req = requested
        return req if SUPPORTED_PROTOCOL_VERSIONS.includes?(req)
      end
      @protocol_version
    end

    private def build_tools_list : Protocol::ToolsListResult
      Protocol::ToolsListResult.new(tools.map { |tool| Protocol::ToolDescriptor.from_tool(tool) })
    end

    private def call_tool(params : Protocol::ToolsCallParams) : ToolResult
      result = @tool_registry.invoke(params.name, params.arguments || {} of String => JSON::Any)
      ToolResult.from_llm(result)
    end

    private def build_resources_list : Protocol::ResourcesListResult
      Protocol::ResourcesListResult.new(resources.map { |res| Protocol::ResourceDescriptor.from_resource(res) })
    end

    private def build_resource_templates_list : Protocol::ResourceTemplatesListResult
      Protocol::ResourceTemplatesListResult.new(
        resource_templates.map { |tpl| Protocol::ResourceTemplateDescriptor.from_template(tpl) }
      )
    end

    private def read_resource(params : Protocol::ResourcesReadParams) : Protocol::ResourcesReadResult
      if res = @resources[params.uri]?
        return Protocol::ResourcesReadResult.new([build_resource_content(res.uri, res.read, res.mime_type, res.binary?)])
      end

      resource_templates.each do |tpl|
        if tpl.matches?(params.uri)
          return Protocol::ResourcesReadResult.new([build_resource_content(params.uri, tpl.read(params.uri), tpl.mime_type, tpl.binary?)])
        end
      end

      raise JSON::RPC::InvalidParamsError.new("Resource not found: #{params.uri}")
    end

    private def build_resource_content(uri : String, data : String, mime_type : String?, binary : Bool) : Protocol::ResourceContent
      if binary
        Protocol::ResourceContent.new(uri: uri, blob: data, mime_type: mime_type)
      else
        Protocol::ResourceContent.new(uri: uri, text: data, mime_type: mime_type)
      end
    end

    private def subscribe_resource(params : Protocol::ResourceSubscribeParams) : Protocol::EmptyResult
      @subscriptions_mutex.synchronize { @subscriptions.add(params.uri) }
      Protocol::EmptyResult.new
    end

    private def unsubscribe_resource(params : Protocol::ResourceSubscribeParams) : Protocol::EmptyResult
      @subscriptions_mutex.synchronize { @subscriptions.delete(params.uri) }
      Protocol::EmptyResult.new
    end

    private def build_prompts_list : Protocol::PromptsListResult
      Protocol::PromptsListResult.new(prompts.map { |prompt| Protocol::PromptDescriptor.from_prompt(prompt) })
    end

    private def get_prompt(params : Protocol::PromptsGetParams) : PromptResult
      prompt = @prompts[params.name]?
      raise JSON::RPC::InvalidParamsError.new("Prompt not found: #{params.name}") unless prompt
      prompt.call(params.arguments || {} of String => String)
    end

    private def handle_complete(params : Protocol::CompleteParams) : Protocol::CompleteResult
      if handler = @completion_handler
        handler.call(params)
      else
        Protocol::CompleteResult.new(Protocol::CompletionValues.new([] of String))
      end
    end

    private def set_logging_level(params : Protocol::SetLoggingLevelParams) : Protocol::EmptyResult
      @log_level = LogLevel.from_wire(params.level)
      Protocol::EmptyResult.new
    rescue ex : ArgumentError
      raise JSON::RPC::InvalidParamsError.new(ex.message || "Invalid log level")
    end
  end
end
