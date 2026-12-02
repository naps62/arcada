defmodule Arcada.Summarizer.Adapters.OpenAITest do
  use Arcada.DataCase, async: false

  import Arcada.SummarizerHelpers

  alias Arcada.Register.Act
  alias Arcada.Summarizer.Adapters.OpenAI

  defp act, do: %Act{id: 1, tipo: "Lei", emitter: "AR", title: "Lei n.º 1/2026", full_text: "x"}

  defp ok_response do
    content =
      Jason.encode!(%{"plain_text" => "Resumo.", "headline" => "Título", "domains" => []})

    %{
      "choices" => [%{"message" => %{"role" => "assistant", "content" => content}}],
      "usage" => %{"prompt_tokens" => 10, "completion_tokens" => 5}
    }
  end

  setup do
    prev = Application.get_env(:arcada, OpenAI, [])

    Application.put_env(
      :arcada,
      OpenAI,
      Keyword.put(prev, :req_options, plug: {Req.Test, OpenAI}, retry: false)
    )

    on_exit(fn -> Application.put_env(:arcada, OpenAI, prev) end)
  end

  defp body(conn) do
    {:ok, raw, _conn} = Plug.Conn.read_body(conn)
    Jason.decode!(raw)
  end

  test "asks for json_object mode" do
    Req.Test.stub(OpenAI, fn conn ->
      assert body(conn)["response_format"] == %{"type" => "json_object"}
      Req.Test.json(conn, ok_response())
    end)

    assert {:ok, %{plain_text: "Resumo."}} =
             OpenAI.summarize(act(), openai_provider(), "amalia-9b", "texto")
  end

  test "retries without response_format when llama.cpp rejects the JSON grammar" do
    test_pid = self()

    Req.Test.stub(OpenAI, fn conn ->
      sent = body(conn)
      send(test_pid, {:request, Map.has_key?(sent, "response_format")})

      if Map.has_key?(sent, "response_format") do
        conn
        |> Plug.Conn.put_status(400)
        |> Req.Test.json(%{
          "error" => %{
            "code" => 400,
            "message" => "Failed to initialize samplers: std::exception",
            "type" => "invalid_request_error"
          }
        })
      else
        Req.Test.json(conn, ok_response())
      end
    end)

    assert {:ok, %{plain_text: "Resumo."}} =
             OpenAI.summarize(act(), openai_provider(), "amalia-9b", "texto")

    assert_received {:request, true}
    assert_received {:request, false}
  end

  test "other 400s are not retried" do
    test_pid = self()

    Req.Test.stub(OpenAI, fn conn ->
      send(test_pid, :request)

      conn
      |> Plug.Conn.put_status(400)
      |> Req.Test.json(%{"error" => %{"message" => "context size exceeded"}})
    end)

    assert {:error, {:http_status, 400}} =
             OpenAI.summarize(act(), openai_provider(), "amalia-9b", "texto")

    assert_received :request
    refute_received :request
  end
end
