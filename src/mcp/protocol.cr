require "json-rpc"
require "./types"

module MCP
  # Typed JSON-RPC 2.0 wire structures and method contracts for the Model Context Protocol.
  module Protocol
    struct EmptyParams
      include JSON::Serializable

      def initialize
      end
    end

    struct EmptyResult
      include JSON::Serializable

      def initialize
      end
    end

    struct PaginatedParams
      include JSON::Serializable

      @[JSON::Field(emit_null: false)]
      getter cursor : String?

      def initialize(@cursor : String? = nil)
      end
    end

    struct ClientInfo
      include JSON::Serializable

      getter name : String
      getter version : String

      def initialize(@name : String, @version : String)
      end
    end

    # --- Client & Server Capabilities ---

    struct RootsCapability
      include JSON::Serializable

      @[JSON::Field(key: "listChanged", emit_null: false)]
      getter? list_changed : Bool?

      def initialize(@list_changed : Bool? = nil)
      end
    end

    struct ClientCapabilities
      include JSON::Serializable

      @[JSON::Field(emit_null: false)]
      getter roots : RootsCapability?

      @[JSON::Field(emit_null: false)]
      getter sampling : JSON::Any?

      @[JSON::Field(emit_null: false)]
      getter elicitation : JSON::Any?

      def initialize(
        @roots : RootsCapability? = nil,
        @sampling : JSON::Any? = nil,
        @elicitation : JSON::Any? = nil,
      )
      end
    end

    struct InitializeParams
      include JSON::Serializable

      @[JSON::Field(key: "protocolVersion", emit_null: false)]
      getter protocol_version : String?

      @[JSON::Field(emit_null: false)]
      getter capabilities : ClientCapabilities?

      @[JSON::Field(key: "clientInfo", emit_null: false)]
      getter client_info : ClientInfo?

      def initialize(
        @protocol_version : String? = nil,
        @capabilities : ClientCapabilities? = nil,
        @client_info : ClientInfo? = nil,
      )
      end
    end

    struct ToolsCapability
      include JSON::Serializable

      @[JSON::Field(key: "listChanged")]
      getter? list_changed : Bool

      def initialize(@list_changed : Bool = false)
      end
    end

    struct ResourcesCapability
      include JSON::Serializable

      getter? subscribe : Bool

      @[JSON::Field(key: "listChanged")]
      getter? list_changed : Bool

      def initialize(@subscribe : Bool = false, @list_changed : Bool = false)
      end
    end

    struct PromptsCapability
      include JSON::Serializable

      @[JSON::Field(key: "listChanged")]
      getter? list_changed : Bool

      def initialize(@list_changed : Bool = false)
      end
    end

    struct ServerCapabilities
      include JSON::Serializable

      getter tools : ToolsCapability

      @[JSON::Field(emit_null: false)]
      getter resources : ResourcesCapability?

      @[JSON::Field(emit_null: false)]
      getter prompts : PromptsCapability?

      @[JSON::Field(emit_null: false)]
      getter logging : JSON::Any?

      @[JSON::Field(emit_null: false)]
      getter completions : JSON::Any?

      def initialize(
        @tools : ToolsCapability = ToolsCapability.new,
        @resources : ResourcesCapability? = nil,
        @prompts : PromptsCapability? = nil,
        @logging : JSON::Any? = nil,
        @completions : JSON::Any? = nil,
      )
      end
    end

    struct InitializeResult
      include JSON::Serializable

      @[JSON::Field(key: "protocolVersion")]
      getter protocol_version : String

      getter capabilities : ServerCapabilities

      @[JSON::Field(key: "serverInfo")]
      getter server_info : ServerInfo

      @[JSON::Field(emit_null: false)]
      getter instructions : String?

      def initialize(
        @protocol_version : String,
        @capabilities : ServerCapabilities,
        @server_info : ServerInfo,
        @instructions : String? = nil,
      )
      end
    end

    # --- Tools ---

    struct ToolDescriptor
      include JSON::Serializable

      getter name : String
      getter description : String

      @[JSON::Field(key: "inputSchema")]
      getter input_schema : JSON::Any

      def initialize(@name : String, @description : String, @input_schema : JSON::Any)
      end

      def self.from_tool(tool : Tool) : self
        new(tool.name, tool.description, JSON.parse(tool.input_schema))
      end
    end

    struct ToolsListResult
      include JSON::Serializable

      getter tools : Array(ToolDescriptor)

      @[JSON::Field(key: "nextCursor", emit_null: false)]
      getter next_cursor : String?

      def initialize(@tools : Array(ToolDescriptor), @next_cursor : String? = nil)
      end
    end

    struct ToolsCallParams
      include JSON::Serializable

      getter name : String

      @[JSON::Field(emit_null: false)]
      getter arguments : Hash(String, JSON::Any)?

      def initialize(@name : String, @arguments : Hash(String, JSON::Any)? = nil)
      end
    end

    # --- Resources & Templates ---

    struct ResourceDescriptor
      include JSON::Serializable

      getter uri : String
      getter name : String

      @[JSON::Field(emit_null: false)]
      getter description : String?

      @[JSON::Field(key: "mimeType", emit_null: false)]
      getter mime_type : String?

      def initialize(
        @uri : String,
        @name : String,
        @description : String? = nil,
        @mime_type : String? = nil,
      )
      end

      def self.from_resource(resource : Resource) : self
        new(resource.uri, resource.name, resource.description, resource.mime_type)
      end
    end

    struct ResourcesListResult
      include JSON::Serializable

      getter resources : Array(ResourceDescriptor)

      @[JSON::Field(key: "nextCursor", emit_null: false)]
      getter next_cursor : String?

      def initialize(@resources : Array(ResourceDescriptor), @next_cursor : String? = nil)
      end
    end

    struct ResourceTemplateDescriptor
      include JSON::Serializable

      @[JSON::Field(key: "uriTemplate")]
      getter uri_template : String

      getter name : String

      @[JSON::Field(emit_null: false)]
      getter description : String?

      @[JSON::Field(key: "mimeType", emit_null: false)]
      getter mime_type : String?

      def initialize(
        @uri_template : String,
        @name : String,
        @description : String? = nil,
        @mime_type : String? = nil,
      )
      end

      def self.from_template(template : ResourceTemplate) : self
        new(template.uri_template, template.name, template.description, template.mime_type)
      end
    end

    struct ResourceTemplatesListResult
      include JSON::Serializable

      @[JSON::Field(key: "resourceTemplates")]
      getter resource_templates : Array(ResourceTemplateDescriptor)

      @[JSON::Field(key: "nextCursor", emit_null: false)]
      getter next_cursor : String?

      def initialize(@resource_templates : Array(ResourceTemplateDescriptor), @next_cursor : String? = nil)
      end
    end

    struct ResourcesReadParams
      include JSON::Serializable

      getter uri : String

      def initialize(@uri : String)
      end
    end

    struct ResourceContent
      include JSON::Serializable

      getter uri : String

      @[JSON::Field(key: "mimeType", emit_null: false)]
      getter mime_type : String?

      @[JSON::Field(emit_null: false)]
      getter text : String?

      @[JSON::Field(emit_null: false)]
      getter blob : String?

      def initialize(
        @uri : String,
        @text : String? = nil,
        @mime_type : String? = nil,
        @blob : String? = nil,
      )
      end
    end

    struct ResourcesReadResult
      include JSON::Serializable

      getter contents : Array(ResourceContent)

      def initialize(@contents : Array(ResourceContent))
      end
    end

    struct ResourceSubscribeParams
      include JSON::Serializable

      getter uri : String

      def initialize(@uri : String)
      end
    end

    struct ResourceUpdatedParams
      include JSON::Serializable

      getter uri : String

      def initialize(@uri : String)
      end
    end

    # --- Prompts ---

    struct PromptDescriptor
      include JSON::Serializable

      getter name : String

      @[JSON::Field(emit_null: false)]
      getter description : String?

      @[JSON::Field(emit_null: false)]
      getter arguments : Array(PromptArgument)?

      def initialize(
        @name : String,
        @description : String? = nil,
        @arguments : Array(PromptArgument)? = nil,
      )
      end

      def self.from_prompt(prompt : Prompt) : self
        args = prompt.arguments.empty? ? nil : prompt.arguments
        new(prompt.name, prompt.description, args)
      end
    end

    struct PromptsListResult
      include JSON::Serializable

      getter prompts : Array(PromptDescriptor)

      @[JSON::Field(key: "nextCursor", emit_null: false)]
      getter next_cursor : String?

      def initialize(@prompts : Array(PromptDescriptor), @next_cursor : String? = nil)
      end
    end

    struct PromptsGetParams
      include JSON::Serializable

      getter name : String

      @[JSON::Field(emit_null: false)]
      getter arguments : Hash(String, String)?

      def initialize(@name : String, @arguments : Hash(String, String)? = nil)
      end
    end

    # --- Core Contracts ---

    INITIALIZE               = JSON::RPC::Method(InitializeParams?, InitializeResult).new("initialize")
    INITIALIZED              = JSON::RPC::NotificationSpec(EmptyParams?).new("notifications/initialized")
    PING                     = JSON::RPC::Method(EmptyParams?, EmptyResult).new("ping")
    TOOLS_LIST               = JSON::RPC::Method(PaginatedParams?, ToolsListResult).new("tools/list")
    TOOLS_CALL               = JSON::RPC::Method(ToolsCallParams, ToolResult).new("tools/call")
    RESOURCES_LIST           = JSON::RPC::Method(PaginatedParams?, ResourcesListResult).new("resources/list")
    RESOURCES_TEMPLATES_LIST = JSON::RPC::Method(PaginatedParams?, ResourceTemplatesListResult).new("resources/templates/list")
    RESOURCES_READ           = JSON::RPC::Method(ResourcesReadParams, ResourcesReadResult).new("resources/read")
    RESOURCES_SUBSCRIBE      = JSON::RPC::Method(ResourceSubscribeParams, EmptyResult).new("resources/subscribe")
    RESOURCES_UNSUBSCRIBE    = JSON::RPC::Method(ResourceSubscribeParams, EmptyResult).new("resources/unsubscribe")
    PROMPTS_LIST             = JSON::RPC::Method(PaginatedParams?, PromptsListResult).new("prompts/list")
    PROMPTS_GET              = JSON::RPC::Method(PromptsGetParams, PromptResult).new("prompts/get")

    TOOLS_LIST_CHANGED     = JSON::RPC::NotificationSpec(EmptyParams?).new("notifications/tools/list_changed")
    RESOURCES_LIST_CHANGED = JSON::RPC::NotificationSpec(EmptyParams?).new("notifications/resources/list_changed")
    RESOURCE_UPDATED       = JSON::RPC::NotificationSpec(ResourceUpdatedParams).new("notifications/resources/updated")
    PROMPTS_LIST_CHANGED   = JSON::RPC::NotificationSpec(EmptyParams?).new("notifications/prompts/list_changed")
  end
end
