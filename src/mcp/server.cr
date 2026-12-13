require "json-rpc"
require "llm-tool"
require "./version"
require "./types"
require "./protocol"

module MCP
  # General-purpose JSON-RPC 2.0 Model Context Protocol (MCP) server built on
  # `JSON::RPC::Server` and `LLM::ToolRegistry`.
  # Supports stdio, any `JSON::RPC::Transport`, or HTTP via `#http_handler`.
  class Server
    getter server_info : ServerInfo
    getter protocol_version : String
    getter rpc_server : JSON::RPC::Server
    getter tool_registry : LLM::ToolRegistry

    @resources = {} of String => Resource
    @resource_order = [] of String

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
      &block : -> String
    ) : self
      register_resource(Resource.new(uri, name, description, mime_type, &block))
    end

    def tools : Array(LLM::Tool)
      @tool_registry.tools
    end

    def resources : Array(Resource)
      @resource_order.compact_map { |uri| @resources[uri]? }
    end

    # Serves MCP JSON-RPC 2.0 requests over any `JSON::RPC::Transport`.
    def serve(transport : JSON::RPC::Transport) : Nil
      @rpc_server.serve(transport)
    end

    # Serves MCP JSON-RPC 2.0 requests over newline-delimited `IO` streams (defaults to stdio).
    def run_stdio(input : IO = STDIN, output : IO = STDOUT) : Nil
      serve(JSON::RPC::Transports::Line.new(input, output))
    end

    # Handles a single raw JSON-RPC 2.0 payload string and returns the JSON response (or `nil` for notifications).
    def handle_json_line(raw : String) : String?
      @rpc_server.handle_json(raw)
    end

    # Returns an `HTTP::Handler` exposing this MCP server over HTTP POST.
    def http_handler(path : String? = nil) : JSON::RPC::HTTPHandler
      JSON::RPC::HTTPHandler.new(@rpc_server, path: path)
    end

    private def register_protocol_handlers : Nil
      @rpc_server.handle(Protocol::INITIALIZE) { |_params| build_initialize_result }
      @rpc_server.on(Protocol::INITIALIZED) { |_params| nil }
      @rpc_server.handle(Protocol::PING) { |_params| Protocol::EmptyResult.new }
      @rpc_server.handle(Protocol::TOOLS_LIST) { |_params| build_tools_list }
      @rpc_server.handle(Protocol::TOOLS_CALL) { |params| call_tool(params) }
      @rpc_server.handle(Protocol::RESOURCES_LIST) { |_params| build_resources_list }
      @rpc_server.handle(Protocol::RESOURCES_READ) { |params| read_resource(params) }
    end

    private def build_initialize_result : Protocol::InitializeResult
      res_cap = @resources.empty? ? nil : Protocol::ResourcesCapability.new(subscribe: false, list_changed: false)
      capabilities = Protocol::ServerCapabilities.new(
        tools: Protocol::ToolsCapability.new(list_changed: false),
        resources: res_cap
      )
      instr = @server_info.instructions
      non_empty_instr = (instr && !instr.empty?) ? instr : nil

      Protocol::InitializeResult.new(
        protocol_version: @protocol_version,
        capabilities: capabilities,
        server_info: @server_info,
        instructions: non_empty_instr
      )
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

    private def read_resource(params : Protocol::ResourcesReadParams) : Protocol::ResourcesReadResult
      res = @resources[params.uri]?
      raise JSON::RPC::InvalidParamsError.new("Resource not found: #{params.uri}") unless res

      content = Protocol::ResourceContent.new(
        uri: res.uri,
        text: res.read,
        mime_type: res.mime_type
      )
      Protocol::ResourcesReadResult.new([content])
    end
  end
end
