require "./spec_helper"

describe MCP::Server do
  it "handles initialize, ping, notifications, tools/list, and tools/call" do
    server = MCP::Server.new(
      name: "demo-mcp",
      version: "1.2.3",
      instructions: "Demo MCP server.",
      auto_register_tools: false
    )
    server.tool(
      name: "sum",
      description: "Sum two integers",
      input_schema: %({"type":"object","properties":{"a":{"type":"integer"},"b":{"type":"integer"}},"required":["a","b"]})
    ) do |args|
      (args["a"].as_i + args["b"].as_i).to_s
    end

    init_raw = server.handle_json_line(%({"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}))
    init_raw.should_not be_nil
    init = JSON.parse(init_raw.to_s)
    init["result"]["protocolVersion"].as_s.should eq(MCP::PROTOCOL_VERSION)
    init["result"]["serverInfo"]["name"].as_s.should eq("demo-mcp")
    init["result"]["serverInfo"]["version"].as_s.should eq("1.2.3")
    init["result"]["instructions"].as_s.should eq("Demo MCP server.")

    server.handle_json_line(%({"jsonrpc":"2.0","method":"notifications/initialized"})).should be_nil

    ping_raw = server.handle_json_line(%({"jsonrpc":"2.0","id":2,"method":"ping"}))
    JSON.parse(ping_raw.to_s)["result"].as_h.should be_empty

    list_raw = server.handle_json_line(%({"jsonrpc":"2.0","id":3,"method":"tools/list"}))
    list = JSON.parse(list_raw.to_s)
    list["result"]["tools"].as_a.size.should eq(1)
    list["result"]["tools"][0]["name"].as_s.should eq("sum")

    call_raw = server.handle_json_line(%({"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"sum","arguments":{"a":17,"b":25}}}))
    call = JSON.parse(call_raw.to_s)
    call["result"]["isError"].as_bool.should be_false
    call["result"]["content"][0]["text"].as_s.should eq("42")
  end

  it "returns isError for unknown tools and raised tool exceptions" do
    server = MCP::Server.new(name: "err-mcp")
    server.tool(name: "boom", description: "Always raises") { |_| raise "exploded" }

    missing = JSON.parse(server.handle_json_line(%({"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"nope","arguments":{}}})).to_s)
    missing["result"]["isError"].as_bool.should be_true
    missing["result"]["content"][0]["text"].as_s.should contain("Unknown tool")

    boom = JSON.parse(server.handle_json_line(%({"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"boom","arguments":{}}})).to_s)
    boom["result"]["isError"].as_bool.should be_true
    boom["result"]["content"][0]["text"].as_s.should contain("exploded")
  end

  it "supports resources/list, resources/read, and run_stdio over IO streams" do
    server = MCP::Server.new(name: "res-mcp")
    server.resource("mem://status", "Status", description: "Current status", mime_type: "application/json") do
      %({"ok":true})
    end

    input = IO::Memory.new(
      %({"jsonrpc":"2.0","id":1,"method":"resources/list"}\n) +
      %({"jsonrpc":"2.0","id":2,"method":"resources/read","params":{"uri":"mem://status"}}\n) +
      %({"jsonrpc":"2.0","id":3,"method":"unknown/method"}\n)
    )
    output = IO::Memory.new
    server.run_stdio(input, output)

    lines = output.to_s.lines
    lines.size.should eq(3)
    JSON.parse(lines[0])["result"]["resources"][0]["uri"].as_s.should eq("mem://status")
    JSON.parse(lines[1])["result"]["contents"][0]["text"].as_s.should eq(%({"ok":true}))
    JSON.parse(lines[2])["error"]["code"].as_i.should eq(-32601)
  end

  it "works end-to-end with typed JSON::RPC::Client and MCP::Protocol contracts" do
    client_t, server_t = JSON::RPC::Transports::Memory.pair

    server = MCP::Server.new(name: "typed-mcp", version: "2.0.0", auto_register_tools: false)
    server.tool(name: "greet", description: "Greet a user") do |args|
      "Hello, #{args["name"].as_s}!"
    end
    server.resource("mem://info", "Info", mime_type: "text/plain") { "ready" }

    spawn { server.serve(server_t) }

    client = JSON::RPC::Client.new(client_t)
    begin
      init = client.call(MCP::Protocol::INITIALIZE, MCP::Protocol::InitializeParams.new)
      init.server_info.name.should eq("typed-mcp")
      init.server_info.version.should eq("2.0.0")

      client.notify(MCP::Protocol::INITIALIZED, nil)

      listed = client.call(MCP::Protocol::TOOLS_LIST, nil)
      listed.tools.map(&.name).should eq(["greet"])

      res = client.call(
        MCP::Protocol::TOOLS_CALL,
        MCP::Protocol::ToolsCallParams.new("greet", {"name" => JSON::Any.new("Crystal")})
      )
      res.is_error?.should be_false
      res.content.first.text.should eq("Hello, Crystal!")

      read = client.call(MCP::Protocol::RESOURCES_READ, MCP::Protocol::ResourcesReadParams.new("mem://info"))
      read.contents.first.text.should eq("ready")
    ensure
      client.close
    end
  end
end
