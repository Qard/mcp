require "json"
require "llm-tool"

module MCP
  alias Tool = LLM::Tool
  alias ProcTool = LLM::ProcTool
  alias JSONSchema = LLM::JSONSchema
  alias ToolRegistry = LLM::ToolRegistry

  class Error < Exception
  end

  # RFC 5424 severity levels used by MCP `logging/setLevel` and `notifications/message`.
  enum LogLevel
    Debug     = 0
    Info      = 1
    Notice    = 2
    Warning   = 3
    Error     = 4
    Critical  = 5
    Alert     = 6
    Emergency = 7

    def to_wire : String
      to_s.downcase
    end

    def self.from_wire(value : String) : self
      case value.strip.downcase
      when "debug"     then Debug
      when "info"      then Info
      when "notice"    then Notice
      when "warning"   then Warning
      when "error"     then Error
      when "critical"  then Critical
      when "alert"     then Alert
      when "emergency" then Emergency
      else
        raise ArgumentError.new("Invalid MCP log level: #{value}")
      end
    end
  end

  struct ServerInfo
    include JSON::Serializable

    getter name : String
    getter version : String

    @[JSON::Field(ignore: true)]
    getter instructions : String?

    def initialize(@name : String, @version : String = "0.1.0", @instructions : String? = nil)
    end
  end

  struct Annotations
    include JSON::Serializable

    @[JSON::Field(emit_null: false)]
    getter audience : Array(String)?

    @[JSON::Field(emit_null: false)]
    getter priority : Float64?

    def initialize(@audience : Array(String)? = nil, @priority : Float64? = nil)
    end
  end

  struct EmbeddedResource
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

  struct ContentItem
    include JSON::Serializable

    getter type : String

    @[JSON::Field(emit_null: false)]
    getter text : String?

    @[JSON::Field(emit_null: false)]
    getter data : String?

    @[JSON::Field(key: "mimeType", emit_null: false)]
    getter mime_type : String?

    @[JSON::Field(emit_null: false)]
    getter uri : String?

    @[JSON::Field(emit_null: false)]
    getter name : String?

    @[JSON::Field(emit_null: false)]
    getter description : String?

    @[JSON::Field(emit_null: false)]
    getter resource : EmbeddedResource?

    @[JSON::Field(emit_null: false)]
    getter annotations : Annotations?

    def initialize(
      @type : String,
      @text : String? = nil,
      @data : String? = nil,
      @mime_type : String? = nil,
      @uri : String? = nil,
      @name : String? = nil,
      @description : String? = nil,
      @resource : EmbeddedResource? = nil,
      @annotations : Annotations? = nil,
    )
    end

    def self.text(value : String, *, annotations : Annotations? = nil) : self
      new(type: "text", text: value, annotations: annotations)
    end

    def self.image(data : String, mime_type : String = "image/png", *, annotations : Annotations? = nil) : self
      new(type: "image", data: data, mime_type: mime_type, annotations: annotations)
    end

    def self.audio(data : String, mime_type : String = "audio/wav", *, annotations : Annotations? = nil) : self
      new(type: "audio", data: data, mime_type: mime_type, annotations: annotations)
    end

    def self.resource(
      uri : String,
      *,
      text : String? = nil,
      blob : String? = nil,
      mime_type : String? = nil,
      annotations : Annotations? = nil,
    ) : self
      new(
        type: "resource",
        resource: EmbeddedResource.new(uri: uri, text: text, blob: blob, mime_type: mime_type),
        annotations: annotations
      )
    end

    def self.resource_link(
      uri : String,
      name : String,
      *,
      mime_type : String? = nil,
      description : String? = nil,
      annotations : Annotations? = nil,
    ) : self
      new(
        type: "resource_link",
        uri: uri,
        name: name,
        mime_type: mime_type,
        description: description,
        annotations: annotations
      )
    end
  end

  struct ToolResult
    include JSON::Serializable

    getter content : Array(ContentItem)

    @[JSON::Field(key: "isError")]
    getter? is_error : Bool = false

    @[JSON::Field(key: "structuredContent", emit_null: false)]
    getter structured_content : JSON::Any?

    def initialize(
      @content : Array(ContentItem),
      @is_error : Bool = false,
      @structured_content : JSON::Any? = nil,
    )
    end

    def self.text(value : String, *, is_error : Bool = false, structured_content : JSON::Any? = nil) : self
      new([ContentItem.text(value)], is_error: is_error, structured_content: structured_content)
    end

    def self.from_llm(result : LLM::ToolResult) : self
      text(result.content, is_error: result.is_error?)
    end
  end

  struct Resource
    alias Handler = Proc(String)

    getter uri : String
    getter name : String
    getter description : String?
    getter mime_type : String?
    getter? binary : Bool
    getter handler : Handler

    def initialize(
      @uri : String,
      @name : String,
      @description : String? = nil,
      @mime_type : String? = nil,
      @binary : Bool = false,
      &@handler : -> String
    )
    end

    def initialize(
      @uri : String,
      @name : String,
      @description : String?,
      @mime_type : String?,
      @handler : Handler,
      @binary : Bool = false,
    )
    end

    def self.blob(
      uri : String,
      name : String,
      description : String? = nil,
      mime_type : String? = "application/octet-stream",
      &handler : -> String
    ) : self
      new(uri: uri, name: name, description: description, mime_type: mime_type, binary: true, &handler)
    end

    def read : String
      @handler.call
    end
  end

  struct ResourceTemplate
    alias Handler = Proc(String, String)

    getter uri_template : String
    getter name : String
    getter description : String?
    getter mime_type : String?
    getter? binary : Bool
    getter handler : Handler

    def initialize(
      @uri_template : String,
      @name : String,
      @description : String? = nil,
      @mime_type : String? = nil,
      @binary : Bool = false,
      &@handler : String -> String
    )
    end

    # Simple URI template prefix/placeholder matcher (e.g. `file:///{path}`).
    def matches?(uri : String) : Bool
      pattern = Regex.escape(@uri_template).gsub(/\\\{[^}]+\\\}/, "(.+)")
      Regex.new("\\A#{pattern}\\z").matches?(uri)
    end

    def read(uri : String) : String
      @handler.call(uri)
    end
  end

  struct PromptArgument
    include JSON::Serializable

    getter name : String

    @[JSON::Field(emit_null: false)]
    getter description : String?

    @[JSON::Field(emit_null: false)]
    getter? required : Bool?

    def initialize(@name : String, @description : String? = nil, @required : Bool? = nil)
    end
  end

  struct PromptMessage
    include JSON::Serializable

    getter role : String
    getter content : ContentItem

    def initialize(@role : String, @content : ContentItem)
    end

    def self.user(text : String) : self
      new("user", ContentItem.text(text))
    end

    def self.assistant(text : String) : self
      new("assistant", ContentItem.text(text))
    end
  end

  struct PromptResult
    include JSON::Serializable

    @[JSON::Field(emit_null: false)]
    getter description : String?

    getter messages : Array(PromptMessage)

    def initialize(@messages : Array(PromptMessage), @description : String? = nil)
    end
  end

  struct Prompt
    alias Handler = Proc(Hash(String, String), PromptResult)

    getter name : String
    getter description : String?
    getter arguments : Array(PromptArgument)
    getter handler : Handler

    def initialize(
      @name : String,
      @description : String? = nil,
      @arguments : Array(PromptArgument) = [] of PromptArgument,
      &@handler : Hash(String, String) -> PromptResult
    )
    end

    def call(arguments : Hash(String, String)) : PromptResult
      @handler.call(arguments)
    end
  end
end
