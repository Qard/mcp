require "json-rpc"
require "./version"
require "./types"
require "./protocol"
require "./protocol_extended"

module MCP
  # Full-spec bidirectional Model Context Protocol (MCP) JSON-RPC 2.0 client.
  #
  # Supports any `JSON::RPC::Transport` (including stdio subprocesses via `.stdio`),
  # all client → server MCP methods, server → client notifications, and reverse
  # handlers for `roots/list`, `sampling/createMessage`, and `elicitation/create`.
  class Client
    alias SamplingHandler = Proc(Protocol::CreateMessageParams, Protocol::CreateMessageResult)
    alias ElicitationHandler = Proc(Protocol::ElicitParams, Protocol::ElicitResult)
    alias LogHandler = Proc(Protocol::LogMessageParams, Nil)
    alias ProgressHandler = Proc(Protocol::ProgressParams, Nil)
    alias ResourceUpdatedHandler = Proc(Protocol::ResourceUpdatedParams, Nil)
    alias VoidHandler = Proc(Nil)

    getter connection : JSON::RPC::Connection
    getter client_info : Protocol::ClientInfo
    getter server_info : ServerInfo? = nil
    getter server_capabilities : Protocol::ServerCapabilities? = nil
    getter negotiated_protocol_version : String? = nil

    @roots = [] of Protocol::Root
    @sampling_handler : SamplingHandler? = nil
    @elicitation_handler : ElicitationHandler? = nil
    @log_handlers = [] of LogHandler
    @progress_handlers = [] of ProgressHandler
    @resource_updated_handlers = [] of ResourceUpdatedHandler
    @tools_changed_handlers = [] of VoidHandler
    @resources_changed_handlers = [] of VoidHandler
    @prompts_changed_handlers = [] of VoidHandler
    @process : Process?
    @extra_ios : Array(IO)

    def initialize(
      transport : JSON::RPC::Transport,
      *,
      name : String = "mcp-crystal-client",
      version : String = MCP::VERSION,
      @roots : Array(Protocol::Root) = [] of Protocol::Root,
      @sampling_handler : SamplingHandler? = nil,
      @elicitation_handler : ElicitationHandler? = nil,
      @process : Process? = nil,
      @extra_ios : Array(IO) = [] of IO,
    )
      @client_info = Protocol::ClientInfo.new(name, version)
      @connection = JSON::RPC::Connection.new(transport)
      register_reverse_handlers
      @connection.start
    end

    # Spawns an MCP server subprocess over stdio and connects a new `MCP::Client` to it.
    def self.stdio(
      command : String,
      args : Array(String) = [] of String,
      *,
      env : Hash(String, String)? = nil,
      chdir : String? = nil,
      name : String = "mcp-crystal-client",
      version : String = MCP::VERSION,
      roots : Array(Protocol::Root) = [] of Protocol::Root,
      sampling_handler : SamplingHandler? = nil,
      elicitation_handler : ElicitationHandler? = nil,
    ) : self
      in_r, in_w = IO.pipe
      out_r, out_w = IO.pipe

      proc = Process.new(
        command: command,
        args: args,
        env: env,
        chdir: chdir,
        input: in_r,
        output: out_w,
        error: Process::Redirect::Close
      )
      in_r.close
      out_w.close

      new(
        JSON::RPC::Transports::Line.new(out_r, in_w),
        name: name,
        version: version,
        roots: roots,
        sampling_handler: sampling_handler,
        elicitation_handler: elicitation_handler,
        process: proc,
        extra_ios: [in_w, out_r] of IO
      )
    end

    # --- Notification & Reverse Handler Registration ---

    def on_log(&block : Protocol::LogMessageParams -> Nil) : self
      @log_handlers << block
      self
    end

    def on_progress(&block : Protocol::ProgressParams -> Nil) : self
      @progress_handlers << block
      self
    end

    def on_resource_updated(&block : Protocol::ResourceUpdatedParams -> Nil) : self
      @resource_updated_handlers << block
      self
    end

    def on_tools_list_changed(&block : -> Nil) : self
      @tools_changed_handlers << block
      self
    end

    def on_resources_list_changed(&block : -> Nil) : self
      @resources_changed_handlers << block
      self
    end

    def on_prompts_list_changed(&block : -> Nil) : self
      @prompts_changed_handlers << block
      self
    end

    def on_sampling(&block : Protocol::CreateMessageParams -> Protocol::CreateMessageResult) : self
      @sampling_handler = block
      @connection.handle(Protocol::SAMPLING_CREATE_MESSAGE, &block)
      self
    end

    def on_elicitation(&block : Protocol::ElicitParams -> Protocol::ElicitResult) : self
      @elicitation_handler = block
      @connection.handle(Protocol::ELICITATION_CREATE, &block)
      self
    end

    def roots=(new_roots : Array(Protocol::Root)) : Array(Protocol::Root)
      @roots = new_roots
      notify_roots_list_changed
      @roots
    end

    def notify_roots_list_changed : Nil
      @connection.notify(Protocol::ROOTS_LIST_CHANGED, nil)
    end

    # --- Client -> Server MCP Methods ---

    def client_capabilities : Protocol::ClientCapabilities
      roots_cap = @roots.empty? ? nil : Protocol::RootsCapability.new(list_changed: true)
      sampling_cap = @sampling_handler ? JSON.parse("{}") : nil
      elicit_cap = @elicitation_handler ? JSON.parse("{}") : nil
      Protocol::ClientCapabilities.new(roots: roots_cap, sampling: sampling_cap, elicitation: elicit_cap)
    end

    def initialize_connection(protocol_version : String = MCP::PROTOCOL_VERSION) : Protocol::InitializeResult
      params = Protocol::InitializeParams.new(
        protocol_version: protocol_version,
        capabilities: client_capabilities,
        client_info: @client_info
      )
      res = @connection.call(Protocol::INITIALIZE, params)
      @server_info = res.server_info
      @server_capabilities = res.capabilities
      @negotiated_protocol_version = res.protocol_version
      @connection.notify(Protocol::INITIALIZED, nil)
      res
    end

    def ping : Protocol::EmptyResult
      @connection.call(Protocol::PING, nil)
    end

    def list_tools(cursor : String? = nil) : Protocol::ToolsListResult
      params = cursor ? Protocol::PaginatedParams.new(cursor) : nil
      @connection.call(Protocol::TOOLS_LIST, params)
    end

    def call_tool(name : String, arguments : Hash(String, JSON::Any)? = nil) : ToolResult
      @connection.call(Protocol::TOOLS_CALL, Protocol::ToolsCallParams.new(name, arguments))
    end

    def list_resources(cursor : String? = nil) : Protocol::ResourcesListResult
      params = cursor ? Protocol::PaginatedParams.new(cursor) : nil
      @connection.call(Protocol::RESOURCES_LIST, params)
    end

    def list_resource_templates(cursor : String? = nil) : Protocol::ResourceTemplatesListResult
      params = cursor ? Protocol::PaginatedParams.new(cursor) : nil
      @connection.call(Protocol::RESOURCES_TEMPLATES_LIST, params)
    end

    def read_resource(uri : String) : Protocol::ResourcesReadResult
      @connection.call(Protocol::RESOURCES_READ, Protocol::ResourcesReadParams.new(uri))
    end

    def subscribe_resource(uri : String) : Protocol::EmptyResult
      @connection.call(Protocol::RESOURCES_SUBSCRIBE, Protocol::ResourceSubscribeParams.new(uri))
    end

    def unsubscribe_resource(uri : String) : Protocol::EmptyResult
      @connection.call(Protocol::RESOURCES_UNSUBSCRIBE, Protocol::ResourceSubscribeParams.new(uri))
    end

    def list_prompts(cursor : String? = nil) : Protocol::PromptsListResult
      params = cursor ? Protocol::PaginatedParams.new(cursor) : nil
      @connection.call(Protocol::PROMPTS_LIST, params)
    end

    def get_prompt(name : String, arguments : Hash(String, String)? = nil) : PromptResult
      @connection.call(Protocol::PROMPTS_GET, Protocol::PromptsGetParams.new(name, arguments))
    end

    def complete(ref : Protocol::CompletionRef, argument : Protocol::CompletionArgument) : Protocol::CompleteResult
      @connection.call(Protocol::COMPLETE, Protocol::CompleteParams.new(ref, argument))
    end

    def logging_level=(level : LogLevel) : Protocol::EmptyResult
      @connection.call(Protocol::LOGGING_SET_LEVEL, Protocol::SetLoggingLevelParams.new(level.to_wire))
    end

    def cancel(request_id : JSON::RPC::ID, reason : String? = nil) : Nil
      @connection.notify(Protocol::CANCELLED, Protocol::CancelledParams.new(request_id, reason))
    end

    def close : Nil
      @connection.close
      @extra_ios.each { |io| io.close rescue nil }
      if proc = @process
        proc.terminate rescue nil
        proc.wait rescue nil
      end
    end

    private def register_reverse_handlers : Nil
      @connection.handle(Protocol::ROOTS_LIST) { |_params| Protocol::RootsListResult.new(@roots) }

      if handler = @sampling_handler
        @connection.handle(Protocol::SAMPLING_CREATE_MESSAGE, &handler)
      end

      if handler = @elicitation_handler
        @connection.handle(Protocol::ELICITATION_CREATE, &handler)
      end

      @connection.on(Protocol::LOG_MESSAGE) { |params| @log_handlers.each(&.call(params)) }
      @connection.on(Protocol::PROGRESS) { |params| @progress_handlers.each(&.call(params)) }
      @connection.on(Protocol::RESOURCE_UPDATED) { |params| @resource_updated_handlers.each(&.call(params)) }
      @connection.on(Protocol::TOOLS_LIST_CHANGED) { |_params| @tools_changed_handlers.each(&.call) }
      @connection.on(Protocol::RESOURCES_LIST_CHANGED) { |_params| @resources_changed_handlers.each(&.call) }
      @connection.on(Protocol::PROMPTS_LIST_CHANGED) { |_params| @prompts_changed_handlers.each(&.call) }
    end
  end

  # Stateless HTTP POST MCP client wrapping `JSON::RPC::HTTPClient`.
  class HTTPClient
    getter rpc_client : JSON::RPC::HTTPClient
    getter client_info : Protocol::ClientInfo

    def initialize(
      uri : String | URI,
      *,
      headers : HTTP::Headers = HTTP::Headers.new,
      timeout : Time::Span? = nil,
      name : String = "mcp-crystal-client",
      version : String = MCP::VERSION,
    )
      @rpc_client = JSON::RPC::HTTPClient.new(uri, headers: headers, timeout: timeout)
      @client_info = Protocol::ClientInfo.new(name, version)
    end

    def initialize_connection(protocol_version : String = MCP::PROTOCOL_VERSION) : Protocol::InitializeResult
      res = @rpc_client.call(
        Protocol::INITIALIZE,
        Protocol::InitializeParams.new(protocol_version: protocol_version, client_info: @client_info)
      )
      @rpc_client.notify(Protocol::INITIALIZED, nil)
      res
    end

    def ping : Protocol::EmptyResult
      @rpc_client.call(Protocol::PING, nil)
    end

    def list_tools(cursor : String? = nil) : Protocol::ToolsListResult
      @rpc_client.call(Protocol::TOOLS_LIST, cursor ? Protocol::PaginatedParams.new(cursor) : nil)
    end

    def call_tool(name : String, arguments : Hash(String, JSON::Any)? = nil) : ToolResult
      @rpc_client.call(Protocol::TOOLS_CALL, Protocol::ToolsCallParams.new(name, arguments))
    end

    def list_resources(cursor : String? = nil) : Protocol::ResourcesListResult
      @rpc_client.call(Protocol::RESOURCES_LIST, cursor ? Protocol::PaginatedParams.new(cursor) : nil)
    end

    def list_resource_templates(cursor : String? = nil) : Protocol::ResourceTemplatesListResult
      @rpc_client.call(Protocol::RESOURCES_TEMPLATES_LIST, cursor ? Protocol::PaginatedParams.new(cursor) : nil)
    end

    def read_resource(uri : String) : Protocol::ResourcesReadResult
      @rpc_client.call(Protocol::RESOURCES_READ, Protocol::ResourcesReadParams.new(uri))
    end

    def list_prompts(cursor : String? = nil) : Protocol::PromptsListResult
      @rpc_client.call(Protocol::PROMPTS_LIST, cursor ? Protocol::PaginatedParams.new(cursor) : nil)
    end

    def get_prompt(name : String, arguments : Hash(String, String)? = nil) : PromptResult
      @rpc_client.call(Protocol::PROMPTS_GET, Protocol::PromptsGetParams.new(name, arguments))
    end

    def complete(ref : Protocol::CompletionRef, argument : Protocol::CompletionArgument) : Protocol::CompleteResult
      @rpc_client.call(Protocol::COMPLETE, Protocol::CompleteParams.new(ref, argument))
    end
  end
end
