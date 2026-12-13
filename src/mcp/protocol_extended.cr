require "json-rpc"
require "./protocol"

module MCP
  module Protocol
    # --- Completions ---

    struct CompletionRef
      include JSON::Serializable

      getter type : String # "ref/prompt" | "ref/resource"

      @[JSON::Field(emit_null: false)]
      getter name : String?

      @[JSON::Field(emit_null: false)]
      getter uri : String?

      def initialize(@type : String, @name : String? = nil, @uri : String? = nil)
      end

      def self.prompt(name : String) : self
        new("ref/prompt", name: name)
      end

      def self.resource(uri : String) : self
        new("ref/resource", uri: uri)
      end
    end

    struct CompletionArgument
      include JSON::Serializable

      getter name : String
      getter value : String

      def initialize(@name : String, @value : String)
      end
    end

    struct CompleteParams
      include JSON::Serializable

      getter ref : CompletionRef
      getter argument : CompletionArgument

      def initialize(@ref : CompletionRef, @argument : CompletionArgument)
      end
    end

    struct CompletionValues
      include JSON::Serializable

      getter values : Array(String)

      @[JSON::Field(emit_null: false)]
      getter total : Int32?

      @[JSON::Field(key: "hasMore", emit_null: false)]
      getter? has_more : Bool?

      def initialize(@values : Array(String), @total : Int32? = nil, @has_more : Bool? = nil)
      end
    end

    struct CompleteResult
      include JSON::Serializable

      getter completion : CompletionValues

      def initialize(@completion : CompletionValues)
      end
    end

    # --- Logging ---

    struct SetLoggingLevelParams
      include JSON::Serializable

      getter level : String

      def initialize(@level : String)
      end
    end

    struct LogMessageParams
      include JSON::Serializable

      getter level : String

      @[JSON::Field(emit_null: false)]
      getter logger : String?

      getter data : JSON::Any

      def initialize(@level : String, @data : JSON::Any, @logger : String? = nil)
      end
    end

    # --- Progress & Cancellation ---

    struct ProgressParams
      include JSON::Serializable

      @[JSON::Field(key: "progressToken")]
      getter progress_token : String | Int64

      getter progress : Float64

      @[JSON::Field(emit_null: false)]
      getter total : Float64?

      @[JSON::Field(emit_null: false)]
      getter message : String?

      def initialize(
        @progress_token : String | Int64,
        @progress : Float64,
        @total : Float64? = nil,
        @message : String? = nil,
      )
      end
    end

    struct CancelledParams
      include JSON::Serializable

      @[JSON::Field(key: "requestId")]
      getter request_id : JSON::RPC::ID

      @[JSON::Field(emit_null: false)]
      getter reason : String?

      def initialize(@request_id : JSON::RPC::ID, @reason : String? = nil)
      end
    end

    # --- Server -> Client: Roots, Sampling, Elicitation ---

    struct Root
      include JSON::Serializable

      getter uri : String

      @[JSON::Field(emit_null: false)]
      getter name : String?

      def initialize(@uri : String, @name : String? = nil)
      end
    end

    struct RootsListResult
      include JSON::Serializable

      getter roots : Array(Root)

      def initialize(@roots : Array(Root))
      end
    end

    struct SamplingMessage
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

    struct ModelHint
      include JSON::Serializable

      @[JSON::Field(emit_null: false)]
      getter name : String?

      def initialize(@name : String? = nil)
      end
    end

    struct ModelPreferences
      include JSON::Serializable

      @[JSON::Field(emit_null: false)]
      getter hints : Array(ModelHint)?

      @[JSON::Field(key: "costPriority", emit_null: false)]
      getter cost_priority : Float64?

      @[JSON::Field(key: "speedPriority", emit_null: false)]
      getter speed_priority : Float64?

      @[JSON::Field(key: "intelligencePriority", emit_null: false)]
      getter intelligence_priority : Float64?

      def initialize(
        @hints : Array(ModelHint)? = nil,
        @cost_priority : Float64? = nil,
        @speed_priority : Float64? = nil,
        @intelligence_priority : Float64? = nil,
      )
      end
    end

    struct CreateMessageParams
      include JSON::Serializable

      getter messages : Array(SamplingMessage)

      @[JSON::Field(key: "maxTokens")]
      getter max_tokens : Int32

      @[JSON::Field(key: "systemPrompt", emit_null: false)]
      getter system_prompt : String?

      @[JSON::Field(key: "modelPreferences", emit_null: false)]
      getter model_preferences : ModelPreferences?

      @[JSON::Field(emit_null: false)]
      getter temperature : Float64?

      @[JSON::Field(key: "stopSequences", emit_null: false)]
      getter stop_sequences : Array(String)?

      def initialize(
        @messages : Array(SamplingMessage),
        @max_tokens : Int32 = 1024,
        @system_prompt : String? = nil,
        @model_preferences : ModelPreferences? = nil,
        @temperature : Float64? = nil,
        @stop_sequences : Array(String)? = nil,
      )
      end
    end

    struct CreateMessageResult
      include JSON::Serializable

      getter role : String
      getter content : ContentItem
      getter model : String

      @[JSON::Field(key: "stopReason", emit_null: false)]
      getter stop_reason : String?

      def initialize(
        @role : String,
        @content : ContentItem,
        @model : String,
        @stop_reason : String? = nil,
      )
      end
    end

    struct ElicitParams
      include JSON::Serializable

      getter message : String

      @[JSON::Field(key: "requestedSchema")]
      getter requested_schema : JSON::Any

      def initialize(@message : String, @requested_schema : JSON::Any)
      end
    end

    struct ElicitResult
      include JSON::Serializable

      getter action : String # "accept" | "decline" | "cancel"

      @[JSON::Field(emit_null: false)]
      getter content : Hash(String, JSON::Any)?

      def initialize(@action : String, @content : Hash(String, JSON::Any)? = nil)
      end
    end

    # --- Extended Contracts ---

    COMPLETE          = JSON::RPC::Method(CompleteParams, CompleteResult).new("completion/complete")
    LOGGING_SET_LEVEL = JSON::RPC::Method(SetLoggingLevelParams, EmptyResult).new("logging/setLevel")
    LOG_MESSAGE       = JSON::RPC::NotificationSpec(LogMessageParams).new("notifications/message")
    PROGRESS          = JSON::RPC::NotificationSpec(ProgressParams).new("notifications/progress")
    CANCELLED         = JSON::RPC::NotificationSpec(CancelledParams).new("notifications/cancelled")

    ROOTS_LIST              = JSON::RPC::Method(EmptyParams?, RootsListResult).new("roots/list")
    ROOTS_LIST_CHANGED      = JSON::RPC::NotificationSpec(EmptyParams?).new("notifications/roots/list_changed")
    SAMPLING_CREATE_MESSAGE = JSON::RPC::Method(CreateMessageParams, CreateMessageResult).new("sampling/createMessage")
    ELICITATION_CREATE      = JSON::RPC::Method(ElicitParams, ElicitResult).new("elicitation/create")
  end
end
