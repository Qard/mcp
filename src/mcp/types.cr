require "json"
require "llm-tool"

module MCP
  alias Tool = LLM::Tool
  alias ProcTool = LLM::ProcTool
  alias JSONSchema = LLM::JSONSchema
  alias ToolRegistry = LLM::ToolRegistry

  class Error < Exception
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

  struct ContentItem
    include JSON::Serializable

    getter type : String

    @[JSON::Field(emit_null: false)]
    getter text : String?

    def initialize(@type : String, @text : String? = nil)
    end

    def self.text(value : String) : self
      new("text", value)
    end
  end

  struct ToolResult
    include JSON::Serializable

    getter content : Array(ContentItem)

    @[JSON::Field(key: "isError")]
    getter? is_error : Bool

    def initialize(@content : Array(ContentItem), @is_error : Bool = false)
    end

    def self.text(value : String, *, is_error : Bool = false) : self
      new([ContentItem.text(value)], is_error: is_error)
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
    getter handler : Handler

    def initialize(
      @uri : String,
      @name : String,
      @description : String? = nil,
      @mime_type : String? = nil,
      &@handler : -> String
    )
    end

    def initialize(
      @uri : String,
      @name : String,
      @description : String?,
      @mime_type : String?,
      @handler : Handler,
    )
    end

    def read : String
      @handler.call
    end
  end
end
