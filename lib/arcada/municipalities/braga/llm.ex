defmodule Arcada.Municipalities.Braga.LLM do
  @moduledoc """
  One structured-JSON completion against the active summarizer provider
  (`Arcada.Admin`), for the Braga pipeline. The existing summarizer adapters are
  shaped around `Act`, so this is a thin generic call over the same providers:

    * `:anthropic` — Messages API with a JSON-schema structured output
    * `:openai`    — chat completions in JSON mode
    * `:ssh`       — `claude -p` over SSH, schema described in the prompt

  `complete/3` returns `{:ok, map, usage}`. Tests swap the module through
  `config :arcada, :braga_llm`.
  """

  require Logger

  alias Arcada.Admin
  alias Arcada.Providers.Provider
  alias Arcada.Summarizer.Adapters.{Api, Ssh}
  alias Arcada.Summarizer.Prompt

  @default_max_tokens 1_500

  @type usage :: %{
          model: String.t() | nil,
          input_tokens: integer | nil,
          output_tokens: integer | nil,
          cost_usd: term
        }

  @doc """
  Complete `user` under `system`, constrained to `schema`. Returns the decoded JSON
  object. `opts[:max_tokens]` caps the reply (default #{@default_max_tokens}); a
  reply cut off by the cap is `{:error, :truncated}`, never a half-parsed object.
  """
  def complete(system, user, schema, opts \\ []) do
    mod = Application.get_env(:arcada, :braga_llm, __MODULE__)

    if mod == __MODULE__,
      do: do_complete(system, user, schema, opts),
      else: mod.complete(system, user, schema, opts)
  end

  defp do_complete(system, user, schema, opts) do
    with {:ok, provider, model} <- provider() do
      started = System.monotonic_time(:millisecond)

      with {:ok, text, usage} <- call(provider, model, system, user, schema, opts),
           {:ok, obj} <- decode(text, opts) do
        {:ok, obj, Map.put(usage, :model, model) |> Map.put(:duration_ms, elapsed(started))}
      else
        {:error, _} = err -> err
        _ -> {:error, :unparseable_reply}
      end
    end
  end

  # With `text_field: "title"`, a plain-text reply (no JSON) is accepted as that
  # field: small models often answer a one-field request with just the text.
  defp decode(text, opts) do
    case Prompt.decode(text) do
      {:ok, _} = ok ->
        ok

      {:error, _} = err ->
        field = opts[:text_field]
        plain = text |> String.trim() |> String.trim("\"")

        if field && plain != "" && not String.contains?(plain, ["{", "}", "\n"]),
          do: {:ok, %{field => plain}},
          else: err
    end
  end

  defp max_tokens(opts), do: Keyword.get(opts, :max_tokens, @default_max_tokens)

  defp elapsed(started), do: System.monotonic_time(:millisecond) - started

  defp provider do
    case {Admin.active_provider(), Admin.active_model()} do
      {%Provider{} = p, model} -> {:ok, p, model || List.first(p.models)}
      _ -> {:error, :no_active_provider}
    end
  end

  defp call(%Provider{kind: :anthropic} = p, model, system, user, schema, opts) do
    body = %{
      "model" => model,
      "max_tokens" => max_tokens(opts),
      "system" => system,
      "messages" => [%{"role" => "user", "content" => user}],
      "output_config" => %{"format" => %{"type" => "json_schema", "schema" => schema}}
    }

    with {:ok, resp} <- Api.request(p, body),
         {:ok, text} <- Api.text_block(resp) do
      u = resp["usage"] || %{}

      {:ok, text,
       %{
         input_tokens: u["input_tokens"],
         output_tokens: u["output_tokens"],
         cost_usd: Api.cost(model, u["input_tokens"], u["output_tokens"])
       }}
    end
  end

  defp call(%Provider{kind: :openai, base_url: base} = p, model, system, user, schema, opts)
       when is_binary(base) and base != "" do
    body = %{
      "model" => model,
      "messages" => [
        %{"role" => "system", "content" => system <> "\n\n" <> json_instruction(schema)},
        %{"role" => "user", "content" => user}
      ],
      "response_format" => %{"type" => "json_object"},
      "max_tokens" => max_tokens(opts),
      "temperature" => 0.2
    }

    headers =
      [{"content-type", "application/json"}] ++
        if(p.api_key in [nil, ""], do: [], else: [{"authorization", "Bearer #{p.api_key}"}])

    url = String.trim_trailing(base, "/") <> "/chat/completions"

    case post_openai(url, headers, body) do
      {:ok, %{status: 200, body: %{"choices" => [%{"finish_reason" => "length"} | _]}}} ->
        Logger.warning("braga llm: reply cut off at max_tokens=#{max_tokens(opts)}")
        {:error, :truncated}

      {:ok, %{status: 200, body: %{"choices" => [%{"message" => %{"content" => c}} | _]} = r}}
      when is_binary(c) ->
        u = r["usage"] || %{}
        {:ok, c, %{input_tokens: u["prompt_tokens"], output_tokens: u["completion_tokens"]}}

      {:ok, %{status: status, body: b}} ->
        Logger.warning(
          "braga llm: openai-compatible #{status}: #{inspect(b) |> String.slice(0, 400)}"
        )

        {:error, {:http_status, status}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp call(%Provider{kind: :ssh, ssh_host: host} = p, model, system, user, schema, _opts)
       when is_binary(host) and host != "" do
    prompt = system <> "\n\n" <> json_instruction(schema) <> "\n\n" <> user
    tmp = Path.join(System.tmp_dir!(), "braga_prompt_#{System.unique_integer([:positive])}")
    File.write!(tmp, prompt)

    try do
      case System.cmd("sh", ["-c", Ssh.ssh_command(p, tmp, model)]) do
        {out, 0} ->
          unwrap_envelope(out)

        {out, code} ->
          Logger.warning("braga llm: ssh exit #{code}: #{String.slice(out, 0, 300)}")
          {:error, {:ssh_exit, code}}
      end
    after
      File.rm(tmp)
    end
  end

  defp call(_provider, _model, _system, _user, _schema, _opts),
    do: {:error, :provider_not_configured}

  # llama.cpp turns json_object into a grammar sampler that some model vocabs
  # reject with a 400; the prompt already demands JSON, so retry once without it.
  defp post_openai(url, headers, body) do
    req = fn b ->
      Req.post(url, json: b, headers: headers, retry: :transient, receive_timeout: 300_000)
    end

    case req.(body) do
      {:ok, %{status: 400}} ->
        Logger.info("braga llm: 400 with json_object; retrying without response_format")
        req.(Map.delete(body, "response_format"))

      other ->
        other
    end
  end

  # `claude -p --output-format json` wraps the reply as `{"result": "...", "usage": ...}`.
  defp unwrap_envelope(out) do
    case Prompt.decode(out) do
      {:ok, %{"result" => result} = env} when is_binary(result) ->
        u = env["usage"] || %{}

        {:ok, result,
         %{
           input_tokens: u["input_tokens"],
           output_tokens: u["output_tokens"],
           cost_usd: env["total_cost_usd"] && Decimal.from_float(env["total_cost_usd"] * 1.0)
         }}

      _ ->
        {:ok, out, %{}}
    end
  end

  # Text-only backends can't be constrained by a schema, so describe it.
  defp json_instruction(schema) do
    "Responde apenas com um objeto JSON (sem texto antes ou depois, sem blocos de código) " <>
      "que cumpra este JSON Schema:\n" <> Jason.encode!(schema)
  end
end
