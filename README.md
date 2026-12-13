# mcp

Full-spec Model Context Protocol (MCP) JSON-RPC 2.0 server and client for Crystal built on [json-rpc](https://github.com/Qard/json-rpc) and [llm-tool](https://github.com/Qard/llm-tool), supporting stdio, any `JSON::RPC::Transport`, and HTTP.

Supports tools (with typed auto-registration via `LLM::Tool`), resources (text & binary blobs), resource templates & subscriptions, prompts, completions, logging, progress/cancellation notifications, and bidirectional `roots/list`, `sampling/createMessage`, and `elicitation/create`.

## Usage

### Type-based tools (auto-registered)

Include `MCP::Tool` in any class or struct with a typed `call(...)` method. Its JSON Schema, argument deserialization, and registration on `MCP::Server` are generated automatically at compile time:

```crystal
require "mcp"

class AddTool
  include MCP::Tool

  tool_name "add"
  description "Add two integers"
  param :a, "First integer"
  param :b, "Second integer"

  def call(a : Int64, b : Int64) : Int64
    a + b
  end
end

# Auto-registers all classes that include MCP::Tool
server = MCP::Server.new(
  name: "my-tool-server",
  version: "0.1.0",
  instructions: "Provides domain tools to AI coding agents."
)

server.run_stdio
```

### MCP Client

```crystal
client = MCP::Client.stdio("my-mcp-server")
client.initialize_connection
tools = client.list_tools
result = client.call_tool("add", {"a" => JSON::Any.new(2), "b" => JSON::Any.new(3)})
client.close
```

Tools with constructor dependencies (or `auto_register false`) can be registered explicitly:

```crystal
server.register_tool(MyStatefulTool.new(db))
```

### Block-based tools

```crystal
server = MCP::Server.new(name: "my-tool-server", auto_register_tools: false)

server.tool(
  name: "add",
  description: "Add two numbers",
  input_schema: %({"type":"object","properties":{"a":{"type":"number"},"b":{"type":"number"}},"required":["a","b"]})
) do |args|
  a = args["a"].as_f? || args["a"].as_i.to_f64
  b = args["b"].as_f? || args["b"].as_i.to_f64
  (a + b).to_s
end

server.run_stdio
```

### MCP Client

```crystal
client = MCP::Client.stdio("my-mcp-server")
client.initialize_connection
tools = client.list_tools
result = client.call_tool("add", {"a" => JSON::Any.new(2), "b" => JSON::Any.new(3)})
client.close
```
