# mcp

Typed Model Context Protocol (MCP) JSON-RPC 2.0 server for Crystal built on [json-rpc](https://github.com/Qard/json-rpc), supporting stdio, any `JSON::RPC::Transport`, or HTTP.

## Usage

```crystal
require "mcp"

server = MCP::Server.new(
  name: "my-tool-server",
  version: "0.1.0",
  instructions: "Provides domain tools to AI coding agents."
)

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
