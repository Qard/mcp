require "./spec_helper"

enum SortOrder
  Asc
  Desc
end

struct FilterOptions
  include JSON::Serializable

  getter tag : String
  getter min_score : Float64?

  def initialize(@tag : String, @min_score : Float64? = nil)
  end
end

struct CalcSummary
  include JSON::Serializable

  getter total : Int64
  getter label : String

  def initialize(@total : Int64, @label : String)
  end
end

class AddNumbers
  include MCP::Tool

  tool_name "add_numbers"
  description "Add two integers and return a summary"
  param :a, "First integer"
  param :b, "Second integer"
  param :label, "Optional label"

  def call(a : Int64, b : Int64, label : String = "sum") : CalcSummary
    CalcSummary.new(total: a + b, label: label)
  end
end

class SearchItems
  include MCP::Tool

  description "Search items with typed options"

  def call(
    query : String,
    order : SortOrder = SortOrder::Asc,
    tags : Array(String)? = nil,
    filter : FilterOptions? = nil,
  ) : String
    parts = [query, order.to_s.downcase]
    parts << tags.join(",") if tags
    if flt = filter
      parts << "tag=#{flt.tag}"
    end
    parts.join("|")
  end
end

class ManualOnlyTool
  include MCP::Tool

  auto_register false
  description "Opted out of auto-registration"

  def call(value : String) : String
    value.upcase
  end
end

class StatefulPrefixTool
  include MCP::Tool

  tool_name "prefix_text"
  description "Prefixes text with a configured prefix"

  def initialize(@prefix : String)
  end

  def call(text : String) : String
    "#{@prefix}#{text}"
  end
end

describe MCP::Tool do
  it "auto-registers classes that include MCP::Tool and generates typed JSON Schemas" do
    server = MCP::Server.new(name: "auto-mcp")
    names = server.tools.map(&.name)

    names.should contain("add_numbers")
    names.should contain("search_items")
    names.should_not contain("manual_only_tool")
    names.should_not contain("prefix_text")

    list = JSON.parse(server.handle_json_line(%({"jsonrpc":"2.0","id":1,"method":"tools/list"})).to_s)
    tools = list["result"]["tools"].as_a

    add_tool = tools.find { |entry| entry["name"].as_s == "add_numbers" }
    add_tool.should_not be_nil
    if add_tool
      add_tool["description"].as_s.should eq("Add two integers and return a summary")
      schema = add_tool["inputSchema"]
      schema["type"].as_s.should eq("object")
      schema["properties"]["a"]["type"].as_s.should eq("integer")
      schema["properties"]["a"]["description"].as_s.should eq("First integer")
      schema["properties"]["b"]["type"].as_s.should eq("integer")
      schema["properties"]["label"]["type"].as_s.should eq("string")
      schema["required"].as_a.map(&.as_s).should eq(["a", "b"])
    end

    search_tool = tools.find { |entry| entry["name"].as_s == "search_items" }
    search_tool.should_not be_nil
    if search_tool
      schema = search_tool["inputSchema"]
      schema["properties"]["query"]["type"].as_s.should eq("string")
      schema["properties"]["order"]["enum"].as_a.map(&.as_s).should eq(["asc", "desc"])
      schema["properties"]["tags"]["type"].as_s.should eq("array")
      schema["properties"]["tags"]["items"]["type"].as_s.should eq("string")
      schema["properties"]["filter"]["type"].as_s.should eq("object")
      schema["properties"]["filter"]["properties"]["tag"]["type"].as_s.should eq("string")
      schema["properties"]["filter"]["required"].as_a.map(&.as_s).should eq(["tag"])
      schema["required"].as_a.map(&.as_s).should eq(["query"])
    end
  end

  it "deserializes typed arguments, applies defaults, and serializes structured return values" do
    server = MCP::Server.new(name: "invoke-mcp")

    # With default label omitted
    call1 = JSON.parse(server.handle_json_line(
      %({"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"add_numbers","arguments":{"a":15,"b":27}}})
    ).to_s)
    call1["result"]["isError"].as_bool.should be_false
    summary = CalcSummary.from_json(call1["result"]["content"][0]["text"].as_s)
    summary.total.should eq(42_i64)
    summary.label.should eq("sum")

    # With enum, array, and nested JSON::Serializable struct
    call2 = JSON.parse(server.handle_json_line(
      %({"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"search_items","arguments":{"query":"crystal","order":"desc","tags":["rpc","mcp"],"filter":{"tag":"v1"}}}})
    ).to_s)
    call2["result"]["isError"].as_bool.should be_false
    call2["result"]["content"][0]["text"].as_s.should eq("crystal|desc|rpc,mcp|tag=v1")

    # Missing required argument returns isError: true
    call3 = JSON.parse(server.handle_json_line(
      %({"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"add_numbers","arguments":{"a":1}}})
    ).to_s)
    call3["result"]["isError"].as_bool.should be_true
    call3["result"]["content"][0]["text"].as_s.should contain("Missing required argument: b")
  end

  it "supports explicit registration for opt-out and stateful tools" do
    server = MCP::Server.new(name: "manual-mcp", auto_register_tools: false)
    server.register_tool(ManualOnlyTool)
    server.register_tool(StatefulPrefixTool.new(">> "))

    res1 = JSON.parse(server.handle_json_line(
      %({"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"manual_only_tool","arguments":{"value":"hello"}}})
    ).to_s)
    res1["result"]["content"][0]["text"].as_s.should eq("HELLO")

    res2 = JSON.parse(server.handle_json_line(
      %({"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"prefix_text","arguments":{"text":"world"}}})
    ).to_s)
    res2["result"]["content"][0]["text"].as_s.should eq(">> world")
  end
end
