require "json"
require "./types"
require "./json_schema"

module MCP
  # Mixin module for defining strongly-typed, auto-registered MCP tools.
  #
  # Include `MCP::Tool` in any class or struct that defines a typed `call(...)`
  # method. The JSON Schema (`#input_schema`), argument deserialization (`#invoke`),
  # and global auto-registration are generated automatically at compile time.
  #
  # ```
  # class AddTool
  #   include MCP::Tool
  #
  #   tool_name "add"
  #   description "Add two integers"
  #   param :a, "First addend"
  #   param :b, "Second addend"
  #
  #   def call(a : Int64, b : Int64) : Int64
  #     a + b
  #   end
  # end
  # ```
  module Tool
    alias Factory = Proc(MCP::Tool)

    @@factories = [] of Factory

    # Registers a factory for auto-discovered `MCP::Tool` classes.
    def self.register_factory(&factory : -> MCP::Tool) : Nil
      @@factories << factory
    end

    # Instantiates and returns all auto-registered `MCP::Tool` classes.
    def self.registered : Array(MCP::Tool)
      @@factories.map(&.call)
    end

    # Creates an ad-hoc block-based `MCP::Tool` (backed by `ProcTool`).
    def self.define(
      name : String,
      description : String,
      input_schema : String = %({"type":"object","properties":{},"additionalProperties":false}),
      &handler : Hash(String, JSON::Any) -> ToolResult | String
    ) : ProcTool
      ProcTool.new(name, description, input_schema, &handler)
    end

    # Creates an ad-hoc `MCP::Tool` from an explicit `Proc`.
    def self.define(
      name : String,
      description : String,
      input_schema : String,
      handler : ProcTool::Handler,
    ) : ProcTool
      ProcTool.new(name, description, input_schema, handler)
    end

    # Converts a typed `call(...)` return value into an `MCP::ToolResult`.
    def self.coerce_result(value) : ToolResult
      case value
      when ToolResult then value
      when String     then ToolResult.text(value)
      when Nil        then ToolResult.text("")
      else                 ToolResult.text(value.to_json)
      end
    end

    # Deserializes a required (or nilable) tool argument from `arguments`.
    def self.deserialize_arg(arguments : Hash(String, JSON::Any), key : String, type : T.class) : T forall T
      if raw = arguments[key]?
        {% if T == JSON::Any %}
          raw
        {% else %}
          T.from_json(raw.to_json)
        {% end %}
      else
        {% if T.nilable? %}
          nil
        {% else %}
          raise ArgumentError.new("Missing required argument: #{key}")
        {% end %}
      end
    end

    # Deserializes an optional tool argument with a default value.
    def self.deserialize_arg(arguments : Hash(String, JSON::Any), key : String, type : T.class, default : T) : T forall T
      if raw = arguments[key]?
        {% if T == JSON::Any %}
          raw
        {% else %}
          T.from_json(raw.to_json)
        {% end %}
      else
        default
      end
    end

    # Returns `true` if `T` is non-nilable (and therefore required when no default is given).
    def self.required_type?(type : T.class) : Bool forall T
      {% if T.nilable? %}
        false
      {% else %}
        true
      {% end %}
    end

    abstract def name : String
    abstract def description : String
    abstract def input_schema : String
    abstract def invoke(arguments : Hash(String, JSON::Any)) : ToolResult

    macro included
      {% unless @type == MCP::ProcTool %}
        MCP_TOOL_PARAM_DESCS = {} of String => String

        macro tool_name(value)
          MCP_TOOL_NAME = \{{value}}
        end

        macro description(value)
          MCP_TOOL_DESCRIPTION = \{{value}}
        end

        macro param(arg_name, desc)
          MCP_TOOL_PARAM_DESCS[\{{arg_name.id.stringify}}] = \{{desc}}
        end

        macro auto_register(enabled)
          MCP_TOOL_AUTO_REGISTER = \{{enabled}}
        end

        macro finished
          {% verbatim do %}
            {% call_method = @type.methods.find { |method| method.name == "call" } %}
            {% unless call_method %}
              {% raise "#{@type} includes MCP::Tool and must define a `call(...)` method" %}
            {% end %}

            def name : String
              {% if @type.has_constant?("MCP_TOOL_NAME") %}
                MCP_TOOL_NAME
              {% else %}
                {{@type.name.split("::").last.underscore}}
              {% end %}
            end

            def description : String
              {% if @type.has_constant?("MCP_TOOL_DESCRIPTION") %}
                MCP_TOOL_DESCRIPTION
              {% else %}
                ""
              {% end %}
            end

            def input_schema : String
              properties = {} of String => JSON::Any
              required = [] of JSON::Any

              {% for arg in call_method.args %}
                {% arg_name = arg.name.stringify %}
                {% arg_type = arg.restriction.is_a?(Nop) ? JSON::Any : arg.restriction %}
                properties[{{arg_name}}] = MCP::JSONSchema.any_for({{arg_type}}, MCP_TOOL_PARAM_DESCS[{{arg_name}}]?)
                {% if arg.default_value.is_a?(Nop) %}
                  if MCP::Tool.required_type?({{arg_type}})
                    required << JSON::Any.new({{arg_name}})
                  end
                {% end %}
              {% end %}

              schema = {
                "type"                 => JSON::Any.new("object"),
                "properties"           => JSON::Any.new(properties),
                "additionalProperties" => JSON::Any.new(false),
              }
              schema["required"] = JSON::Any.new(required) unless required.empty?
              schema.to_json
            end

            def invoke(arguments : Hash(String, JSON::Any)) : MCP::ToolResult
              {% for arg, idx in call_method.args %}
                {% arg_name = arg.name.stringify %}
                {% arg_type = arg.restriction.is_a?(Nop) ? JSON::Any : arg.restriction %}
                {% if arg.default_value.is_a?(Nop) %}
                  __mcp_arg_{{idx}} = MCP::Tool.deserialize_arg(arguments, {{arg_name}}, {{arg_type}})
                {% else %}
                  __mcp_arg_{{idx}} = MCP::Tool.deserialize_arg(arguments, {{arg_name}}, {{arg_type}}, {{arg.default_value}})
                {% end %}
              {% end %}

              result = call(
                {% for arg, idx in call_method.args %}
                  {{arg.name}}: __mcp_arg_{{idx}},
                {% end %}
              )
              MCP::Tool.coerce_result(result)
            end

            {% should_auto = !@type.abstract? && (!@type.has_constant?("MCP_TOOL_AUTO_REGISTER") || @type.constant("MCP_TOOL_AUTO_REGISTER") != false) %}
            {% init_methods = @type.methods.select { |method| method.name == "initialize" } %}
            {% zero_arg_constructible = init_methods.empty? || init_methods.any? { |init| init.args.all? { |arg| !arg.default_value.is_a?(Nop) } } %}
            {% if should_auto && zero_arg_constructible %}
              MCP::Tool.register_factory { {{@type}}.new.as(MCP::Tool) }
            {% end %}
          {% end %}
        end
      {% end %}
    end
  end

  # Block-based `MCP::Tool` implementation created via `MCP::Tool.new` or `MCP::Server#tool`.
  struct ProcTool
    include Tool

    alias Handler = Proc(Hash(String, JSON::Any), ToolResult | String)

    getter name : String
    getter description : String
    getter input_schema : String
    getter handler : Handler

    def initialize(
      @name : String,
      @description : String,
      @input_schema : String = %({"type":"object","properties":{},"additionalProperties":false}),
      &@handler : Hash(String, JSON::Any) -> ToolResult | String
    )
    end

    def initialize(
      @name : String,
      @description : String,
      @input_schema : String,
      @handler : Handler,
    )
    end

    def invoke(arguments : Hash(String, JSON::Any)) : ToolResult
      Tool.coerce_result(@handler.call(arguments))
    end

    def call(arguments : Hash(String, JSON::Any)) : ToolResult
      invoke(arguments)
    end
  end
end
