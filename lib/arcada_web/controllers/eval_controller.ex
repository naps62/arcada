defmodule ArcadaWeb.EvalController do
  @moduledoc """
  Authenticated prod eval endpoint: `POST /_eval` runs an Elixir expression and
  returns its captured IO output plus `inspect/2` of the result.

  This is remote code execution by design. It is entirely disabled (404) unless
  `config :arcada, :eval_token` is set, which `config/runtime.exs` does from the
  `ARCADA_EVAL_TOKEN` env var. Callers send `Authorization: Bearer <token>`,
  compared in constant time. Every request is logged (caller ip, sha256 of the
  expression, duration, outcome), never the token or the expression itself.
  """

  use ArcadaWeb, :controller

  require Logger

  @default_timeout_ms 10_000
  @max_timeout_ms 60_000
  @default_max_output 20_000
  @max_heap_words 50_000_000

  def run(conn, params) do
    case Application.get_env(:arcada, :eval_token) do
      token when is_binary(token) and token != "" -> authenticated(conn, params, token)
      _ -> send_resp(conn, 404, "Not Found")
    end
  end

  defp authenticated(conn, params, token) do
    if authorized?(conn, token) do
      evaluate(conn, params)
    else
      log(conn, nil, 0, "unauthorized")

      conn
      |> put_status(:unauthorized)
      |> json(%{error: "unauthorized"})
    end
  end

  defp authorized?(conn, token) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> given] -> Plug.Crypto.secure_compare(given, token)
      _ -> false
    end
  end

  defp evaluate(conn, %{"expression" => expr} = params) when is_binary(expr) do
    timeout = timeout(params)
    started = System.monotonic_time(:millisecond)
    {status, body} = run_expression(expr, timeout)
    log(conn, expr, System.monotonic_time(:millisecond) - started, to_string(status))

    conn
    |> put_status(if status == :ok, do: 200, else: 422)
    |> json(body)
  end

  defp evaluate(conn, _params) do
    conn
    |> put_status(:bad_request)
    |> json(%{error: "missing \"expression\" string"})
  end

  defp timeout(%{"timeout_ms" => ms}) when is_integer(ms) and ms > 0, do: min(ms, @max_timeout_ms)
  defp timeout(_), do: @default_timeout_ms

  defp run_expression(expr, timeout) do
    {:ok, io} = StringIO.open("")

    task =
      Task.async(fn ->
        Process.flag(:max_heap_size, %{size: @max_heap_words, kill: true, error_logger: false})
        Process.group_leader(self(), io)

        try do
          {result, _binding} = Code.eval_string(expr)
          {:ok, inspect(result, limit: 200, printable_limit: 4_000, pretty: true)}
        catch
          kind, reason -> {:error, Exception.format(kind, reason, __STACKTRACE__)}
        end
      end)

    outcome =
      case Task.yield(task, timeout) || Task.shutdown(task, :brutal_kill) do
        {:ok, res} -> res
        {:exit, reason} -> {:error, "evaluation crashed: " <> inspect(reason, limit: 20)}
        nil -> {:error, "timeout after #{timeout}ms"}
      end

    {_, output} = StringIO.contents(io)
    StringIO.close(io)
    output = truncate(output)

    case outcome do
      {:ok, result} -> {:ok, %{output: output, result: result}}
      {:error, msg} -> {:error, %{output: output, error: truncate(msg)}}
    end
  end

  defp truncate(text) do
    max = Application.get_env(:arcada, :eval_max_output, @default_max_output)

    if byte_size(text) > max do
      String.slice(text, 0, max) <> "\n...[truncated, #{byte_size(text) - max} more bytes]"
    else
      text
    end
  end

  defp log(conn, expr, duration_ms, outcome) do
    hash = if expr, do: :crypto.hash(:sha256, expr) |> Base.encode16(case: :lower)

    Logger.info(
      "eval request " <>
        "at=#{DateTime.utc_now() |> DateTime.to_iso8601()} " <>
        "remote_ip=#{conn.remote_ip |> :inet.ntoa() |> to_string()} " <>
        "sha256=#{hash || "-"} duration_ms=#{duration_ms} outcome=#{outcome}"
    )
  end
end
