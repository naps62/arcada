defmodule ArcadaWeb.EvalControllerTest do
  use ArcadaWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  require Logger

  @token "test-eval-token"

  defp set_token(token) do
    old = Application.get_env(:arcada, :eval_token)

    if token,
      do: Application.put_env(:arcada, :eval_token, token),
      else: Application.delete_env(:arcada, :eval_token)

    on_exit(fn ->
      if old,
        do: Application.put_env(:arcada, :eval_token, old),
        else: Application.delete_env(:arcada, :eval_token)
    end)
  end

  defp eval(conn, expr, token \\ @token, extra \\ %{}) do
    conn = if token, do: put_req_header(conn, "authorization", "Bearer " <> token), else: conn
    post(conn, "/_eval", Map.put(extra, "expression", expr))
  end

  describe "disabled" do
    test "404 when the token is unset, even with a header", %{conn: conn} do
      set_token(nil)
      assert conn |> eval("1 + 1") |> response(404)
    end

    test "404 when the token is empty", %{conn: conn} do
      set_token("")
      assert conn |> eval("1 + 1", "") |> response(404)
    end
  end

  describe "auth" do
    setup do: set_token(@token)

    test "missing token is 401", %{conn: conn} do
      assert %{"error" => "unauthorized"} = conn |> eval("1 + 1", nil) |> json_response(401)
    end

    test "wrong token is 401", %{conn: conn} do
      assert conn |> eval("1 + 1", "nope") |> json_response(401)
    end

    test "right token evaluates", %{conn: conn} do
      assert %{"result" => "2", "output" => ""} = conn |> eval("1 + 1") |> json_response(200)
    end
  end

  describe "evaluation" do
    setup do: set_token(@token)

    test "captures IO output and inspects the result", %{conn: conn} do
      body = conn |> eval(~s|IO.puts("hi"); %{a: 1}|) |> json_response(200)
      assert body["output"] == "hi\n"
      assert body["result"] =~ "a: 1"
    end

    test "raised errors return 422 with the message", %{conn: conn} do
      body = conn |> eval(~s|IO.puts("before"); raise "boom"|) |> json_response(422)
      assert body["error"] =~ "boom"
      assert body["output"] == "before\n"
    end

    test "syntax errors return 422", %{conn: conn} do
      assert %{"error" => _} = conn |> eval("1 +") |> json_response(422)
    end

    test "timeout kills the evaluation", %{conn: conn} do
      body =
        conn |> eval("Process.sleep(5_000)", @token, %{"timeout_ms" => 50}) |> json_response(422)

      assert body["error"] =~ "timeout after 50ms"
    end

    test "output is capped", %{conn: conn} do
      Application.put_env(:arcada, :eval_max_output, 100)
      on_exit(fn -> Application.delete_env(:arcada, :eval_max_output) end)
      body = conn |> eval(~s|IO.write(String.duplicate("x", 5_000))|) |> json_response(200)
      assert body["output"] =~ "[truncated"
      assert byte_size(body["output"]) < 200
    end

    test "missing expression is 400", %{conn: conn} do
      conn = put_req_header(conn, "authorization", "Bearer " <> @token)
      assert conn |> post("/_eval", %{}) |> json_response(400)
    end

    test "logs the hash, never the token or expression", %{conn: conn} do
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: :warning) end)
      log = capture_log(fn -> eval(conn, "40 + 2") end)
      hash = :crypto.hash(:sha256, "40 + 2") |> Base.encode16(case: :lower)
      assert log =~ hash
      assert log =~ "outcome=ok"
      refute log =~ @token
      refute log =~ "40 + 2"
    end
  end
end
