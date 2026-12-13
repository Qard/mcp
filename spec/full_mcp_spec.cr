require "./spec_helper"

describe "Full MCP Spec (Client + Server)" do
  it "supports prompts, resource templates, binary blobs, subscriptions, completions, logging, progress, cancellation, and reverse RPCs" do
    client_t, server_t = JSON::RPC::Transports::Memory.pair

    cancelled_ids = Channel(JSON::RPC::ID).new(2)
    server = MCP::Server.new(name: "full-mcp", version: "1.0.0", auto_register_tools: false)

    server.tool("inspect", "Calls back into client roots, sampling, and elicitation") do |_args|
      roots = server.list_roots
      sampled = server.create_message(
        MCP::Protocol::CreateMessageParams.new([MCP::Protocol::SamplingMessage.user("Summarize")])
      )
      elicit = server.elicit(
        MCP::Protocol::ElicitParams.new("Confirm?", JSON.parse(%({"type":"object"})))
      )
      server.send_progress("tok-1", 1.0, total: 1.0, message: "done")
      "roots=#{roots.first.uri}|sample=#{sampled.content.text}|elicit=#{elicit.action}"
    end

    server.register_resource(MCP::Resource.blob("mem://bin", "Binary", mime_type: "application/octet-stream") { "AQID" })
    server.resource_template("mem://docs/{slug}", "Doc", description: "Dynamic docs", mime_type: "text/markdown") do |uri|
      "# #{uri.lchop("mem://docs/")}"
    end

    server.prompt(
      "review",
      description: "Code review prompt",
      arguments: [MCP::PromptArgument.new("file", description: "File path", required: true)]
    ) do |args|
      MCP::PromptResult.new(
        [MCP::PromptMessage.user("Review #{args["file"]? || "unknown"}")],
        description: "Review prompt"
      )
    end

    server.on_complete do |params|
      vals = ["alpha", "apricot", "banana"].select(&.starts_with?(params.argument.value))
      MCP::Protocol::CompleteResult.new(MCP::Protocol::CompletionValues.new(vals, total: vals.size, has_more: false))
    end

    server.on_cancelled { |params| cancelled_ids.send(params.request_id) }

    spawn { server.serve(server_t) }

    logs = Channel(MCP::Protocol::LogMessageParams).new(4)
    progress_ch = Channel(MCP::Protocol::ProgressParams).new(2)
    updated_uris = Channel(String).new(2)
    tools_changed = Channel(Bool).new(1)

    client = MCP::Client.new(
      client_t,
      roots: [MCP::Protocol::Root.new("file:///workspace", name: "Workspace")],
      sampling_handler: ->(_params : MCP::Protocol::CreateMessageParams) {
        MCP::Protocol::CreateMessageResult.new("assistant", MCP::ContentItem.text("summary-ok"), "mock-model", "endTurn")
      },
      elicitation_handler: ->(_params : MCP::Protocol::ElicitParams) {
        MCP::Protocol::ElicitResult.new("accept", {"ok" => JSON::Any.new(true)})
      }
    )
    client.on_log { |params| logs.send(params) }
    client.on_progress { |params| progress_ch.send(params) }
    client.on_resource_updated { |params| updated_uris.send(params.uri) }
    client.on_tools_list_changed { tools_changed.send(true) }

    begin
      # Protocol version negotiation
      init = client.initialize_connection("2025-03-26")
      init.protocol_version.should eq("2025-03-26")
      init.capabilities.prompts.should_not be_nil
      init.capabilities.resources.try(&.subscribe?).should be_true
      init.capabilities.logging.should_not be_nil
      init.capabilities.completions.should_not be_nil

      client.ping

      # Prompts
      plist = client.list_prompts
      plist.prompts.map(&.name).should eq(["review"])
      pget = client.get_prompt("review", {"file" => "src/main.cr"})
      pget.messages.first.content.text.should eq("Review src/main.cr")

      # Resource templates & binary blob resource
      tpls = client.list_resource_templates
      tpls.resource_templates.map(&.uri_template).should eq(["mem://docs/{slug}"])

      doc = client.read_resource("mem://docs/intro")
      doc.contents.first.text.should eq("# intro")

      bin = client.read_resource("mem://bin")
      bin.contents.first.blob.should eq("AQID")
      bin.contents.first.text.should be_nil

      # Resource subscriptions & update notifications
      client.subscribe_resource("mem://docs/intro")
      server.notify_resource_updated("mem://docs/intro")
      updated_uris.receive.should eq("mem://docs/intro")
      client.unsubscribe_resource("mem://docs/intro")
      server.subscribed?("mem://docs/intro").should be_false

      # Completions
      comp = client.complete(MCP::Protocol::CompletionRef.prompt("review"), MCP::Protocol::CompletionArgument.new("file", "ap"))
      comp.completion.values.should eq(["apricot"])

      # Logging level filtering
      client.logging_level = MCP::LogLevel::Warning
      server.send_log(MCP::LogLevel::Info, "ignored info")
      server.send_log(MCP::LogLevel::Error, "real error", logger: "mcp.test")
      log_msg = logs.receive
      log_msg.level.should eq("error")
      log_msg.data.as_s.should eq("real error")
      log_msg.logger.should eq("mcp.test")

      # Bidirectional tool call (roots + sampling + elicitation + progress)
      tool_res = client.call_tool("inspect")
      tool_res.is_error?.should be_false
      tool_res.content.first.text.should eq("roots=file:///workspace|sample=summary-ok|elicit=accept")
      prog = progress_ch.receive
      prog.progress_token.should eq("tok-1")
      prog.progress.should eq(1.0)
      prog.message.should eq("done")

      # List-changed notification
      server.notify_tools_list_changed
      tools_changed.receive.should be_true

      # Cancellation notification
      client.cancel(99_i64, reason: "user aborted")
      cancelled_ids.receive.should eq(99_i64)
    ensure
      client.close
    end
  end

  it "works over HTTP with MCP::HTTPClient and Server#http_handler" do
    server = MCP::Server.new(name: "http-mcp", auto_register_tools: false)
    server.tool("echo", "Echoes text", &.["text"].as_s)
    server.prompt("hi") { |_| MCP::PromptResult.new([MCP::PromptMessage.user("hello")]) }

    http_server = HTTP::Server.new([server.http_handler(path: "/mcp")])
    addr = http_server.bind_tcp("127.0.0.1", 0)
    spawn { http_server.listen }

    begin
      client = MCP::HTTPClient.new("http://127.0.0.1:#{addr.port}/mcp")
      init = client.initialize_connection
      init.server_info.name.should eq("http-mcp")

      res = client.call_tool("echo", {"text" => JSON::Any.new("via-http")})
      res.content.first.text.should eq("via-http")

      client.get_prompt("hi").messages.first.content.text.should eq("hello")
    ensure
      http_server.close
    end
  end
end
