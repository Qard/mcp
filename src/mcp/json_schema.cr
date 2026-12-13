require "json"

module MCP
  # Compile-time JSON Schema generator for Crystal types used in typed `MCP::Tool` parameters.
  module JSONSchema
    # Builds a JSON Schema object for Crystal type `T`.
    def self.for(type : T.class, description : String? = nil) : Hash(String, JSON::Any) forall T
      schema = build_schema(T)
      if desc = description
        schema["description"] = JSON::Any.new(desc) unless desc.empty?
      end
      schema
    end

    # Builds a JSON Schema `JSON::Any` node for Crystal type `T`.
    def self.any_for(type : T.class, description : String? = nil) : JSON::Any forall T
      JSON::Any.new(self.for(T, description))
    end

    private def self.build_schema(type : T.class) : Hash(String, JSON::Any) forall T
      {% if T.nilable? %}
        {% non_nil = T.union_types.reject { |union_type| union_type == Nil } %}
        {% if non_nil.size == 1 %}
          build_schema({{non_nil.first}})
        {% else %}
          {"anyOf" => JSON::Any.new([
            {% for member in non_nil %}
              JSON::Any.new(build_schema({{member}})),
            {% end %}
          ] of JSON::Any)}
        {% end %}
      {% elsif T == String %}
        {"type" => JSON::Any.new("string")}
      {% elsif T == Bool %}
        {"type" => JSON::Any.new("boolean")}
      {% elsif T == Int8 || T == Int16 || T == Int32 || T == Int64 || T == Int128 || T == UInt8 || T == UInt16 || T == UInt32 || T == UInt64 || T == UInt128 %}
        {"type" => JSON::Any.new("integer")}
      {% elsif T == Float32 || T == Float64 %}
        {"type" => JSON::Any.new("number")}
      {% elsif T < Enum %}
        values = T.names.map { |member_name| JSON::Any.new(member_name.underscore) }
        {
          "type" => JSON::Any.new("string"),
          "enum" => JSON::Any.new(values),
        }
      {% elsif T < Array %}
        {% elem_type = T.type_vars.first %}
        {
          "type"  => JSON::Any.new("array"),
          "items" => JSON::Any.new(build_schema({{elem_type}})),
        }
      {% elsif T < Hash %}
        {% val_type = T.type_vars[1] %}
        {
          "type"                 => JSON::Any.new("object"),
          "additionalProperties" => JSON::Any.new(build_schema({{val_type}})),
        }
      {% elsif T < JSON::Serializable %}
        build_object_schema(T)
      {% elsif T == JSON::Any %}
        {} of String => JSON::Any
      {% else %}
        {"type" => JSON::Any.new("string")}
      {% end %}
    end

    private def self.build_object_schema(type : T.class) : Hash(String, JSON::Any) forall T
      properties = {} of String => JSON::Any
      required = [] of JSON::Any

      {% for ivar in T.instance_vars %}
        {% ann = ivar.annotation(JSON::Field) %}
        {% unless ann && ann[:ignore] %}
          {% key = (ann && ann[:key]) ? ann[:key] : ivar.name.stringify %}
          properties[{{key}}] = JSON::Any.new(build_schema({{ivar.type}}))
          {% unless ivar.type.nilable? || ivar.has_default_value? %}
            required << JSON::Any.new({{key}})
          {% end %}
        {% end %}
      {% end %}

      schema = {
        "type"                 => JSON::Any.new("object"),
        "properties"           => JSON::Any.new(properties),
        "additionalProperties" => JSON::Any.new(false),
      }
      schema["required"] = JSON::Any.new(required) unless required.empty?
      schema
    end
  end
end
