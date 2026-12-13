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

    struct ClientInfo
      include JSON::Serializable

      getter name : String
      getter version : String

      def initialize(@name : String, @version : String)
      end
    end

    struct InitializeParams
      include JSON::Serializable

      @[JSON::Field(key: "protocolVersion", emit_null: false)]
      getter protocol_version : String?

      @[JSON::Field(emit_null: false)]
      getter capabilities : JSON::Any?

      @[JSON::Field(key: "clientInfo", emit_null: false)]
      getter client_info : ClientInfo?

      def initialize(
        @protocol_version : String? = nil,
        @capabilities : JSON::Any? = nil,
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

    struct ServerCapabilities
      include JSON::Serializable

      getter tools : ToolsCapability

      @[JSON::Field(emit_null: false)]
      getter resources : ResourcesCapability?

      def initialize(@tools : ToolsCapability = ToolsCapability.new, @resources : ResourcesCapability? = nil)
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

      def initialize(@tools : Array(ToolDescriptor))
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

      def initialize(@resources : Array(ResourceDescriptor))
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

      getter text : String

      def initialize(@uri : String, @text : String, @mime_type : String? = nil)
      end
    end

    struct ResourcesReadResult
      include JSON::Serializable

      getter contents : Array(ResourceContent)

      def initialize(@contents : Array(ResourceContent))
      end
    end

    INITIALIZE     = JSON::RPC::Method(InitializeParams?, InitializeResult).new("initialize")
    INITIALIZED    = JSON::RPC::NotificationSpec(EmptyParams?).new("notifications/initialized")
    PING           = JSON::RPC::Method(EmptyParams?, EmptyResult).new("ping")
    TOOLS_LIST     = JSON::RPC::Method(EmptyParams?, ToolsListResult).new("tools/list")
    TOOLS_CALL     = JSON::RPC::Method(ToolsCallParams, ToolResult).new("tools/call")
    RESOURCES_LIST = JSON::RPC::Method(EmptyParams?, ResourcesListResult).new("resources/list")
    RESOURCES_READ = JSON::RPC::Method(ResourcesReadParams, ResourcesReadResult).new("resources/read")
  end
end
