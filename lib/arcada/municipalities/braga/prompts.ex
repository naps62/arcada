defmodule Arcada.Municipalities.Braga.Prompts do
  @moduledoc """
  Prompts and JSON schemas for the Braga pipeline: a per-item summary with a
  relevance triage, then one daily digest over those summaries. Bump
  `version/0` whenever either changes so stored rows record what produced them.
  """

  @version "2026-12-15.1"
  def version, do: @version

  @categories ~w(urbanismo mobilidade ambiente habitacao saude educacao cultura desporto
                 acao_social financas regulamentos pessoal obras outro)
  def categories, do: @categories

  @item_system """
  És um jornalista local que explica a atividade da Câmara Municipal de Braga a um \
  morador, em português do dia-a-dia. Recebes um documento (edital, aviso, regulamento, \
  ordem de trabalhos ou notícia) e devolves um resumo curto e uma triagem.

  Resumo: 1 a 3 frases curtas, voz ativa, sem jargão jurídico nem fórmulas burocráticas. \
  Diz o que acontece, onde (rua, freguesia, lugar) e para quem, e a data ou o prazo se \
  existirem. Não inventes nada que não esteja no texto. Não nomeies o Presidente da Câmara \
  nem cites artigos de lei.

  Título: 6 a 10 palavras que digam sozinhas o que acontece.

  Relevância para um morador de Braga:
  - alta: muda regras, taxas, serviços ou o dia-a-dia de muita gente (regulamentos novos \
  ou alterados, consultas públicas com prazo, cortes de trânsito importantes, apoios, \
  decisões de investimento).
  - media: afeta uma zona, rua ou grupo concreto (alterações a loteamentos, cortes \
  pontuais de trânsito, concursos para empresas, eventos).
  - baixa: rotina administrativa que quase ninguém precisa de ler (notificações a um \
  interessado, procedimentos de pessoal, designações internas, retificações menores).

  Em key_date escreve a data ou o prazo mais importante (por exemplo "até 25 de dezembro"), \
  ou deixa vazio se não houver.

  Marca "routine" como verdadeiro quando o documento é um ato administrativo repetitivo \
  do mesmo tipo que sai todos os dias.
  """

  def item_system, do: @item_system

  def item_schema do
    %{
      "type" => "object",
      "additionalProperties" => false,
      "required" => ["headline", "summary", "relevance", "category", "key_date", "routine"],
      "properties" => %{
        "headline" => %{"type" => "string"},
        "summary" => %{"type" => "string"},
        "relevance" => %{"type" => "string", "enum" => ~w(alta media baixa)},
        "category" => %{"type" => "string", "enum" => @categories},
        # Plain string (empty when none): nullable unions are not accepted by every
        # structured-output backend.
        "key_date" => %{"type" => "string"},
        "routine" => %{"type" => "boolean"}
      }
    }
  end

  @doc "User message for one item."
  def item_user(item, text) do
    """
    Fonte: #{item.source}
    Tipo: #{item.kind || "—"}
    Número: #{item.number || "—"}
    Data: #{item.published_at || "—"}
    Título: #{item.title || "—"}

    Texto:
    #{text}
    """
  end

  @digest_system """
  És o editor do boletim diário "O que se passa em Braga": um único post, em português do \
  dia-a-dia, que diz a um morador o que a Câmara Municipal de Braga publicou num dia. \
  Recebes os resumos dos documentos desse dia (com id, relevância e categoria).

  Regras:
  - Escolhe o que merece estar no post. Deixa de fora o que é rotina sem interesse geral \
  (relevância baixa e rotineira). Se nada merece um post, devolve worth_posting falso.
  - Junta duplicados: o mesmo ato aparece muitas vezes (por exemplo um edital da Câmara e o \
  aviso correspondente no Diário da República, ou editais quase iguais para lotes \
  diferentes). Uma entrada só, com todos os ids em item_ids.
  - Agrupa entradas parecidas (vários cortes de trânsito, vários loteamentos) numa só \
  frase que enumere o essencial, em vez de uma linha por documento.
  - Ordena as secções do mais importante para o menos importante; dentro de cada secção, \
  o mais importante primeiro. 1 a 6 secções, cada uma com um título curto.
  - Cada entrada: 1 a 2 frases, voz ativa, com o onde, o para quem e a data ou prazo. \
  Usa só o que está nos resumos; não inventes.
  - Título do post: uma frase que diga o essencial do dia. Introdução: 1 frase, opcional \
  (vazia se não acrescentar nada).
  - Todos os ids que escolheres têm de existir na lista recebida. Lista em \
  omitted_item_ids os que deixaste de fora de propósito.
  """

  def digest_system, do: @digest_system

  def digest_schema do
    %{
      "type" => "object",
      "additionalProperties" => false,
      "required" => ["worth_posting", "title", "intro", "sections", "omitted_item_ids"],
      "properties" => %{
        "worth_posting" => %{"type" => "boolean"},
        "title" => %{"type" => "string"},
        "intro" => %{"type" => "string"},
        "sections" => %{
          "type" => "array",
          "items" => %{
            "type" => "object",
            "additionalProperties" => false,
            "required" => ["title", "entries"],
            "properties" => %{
              "title" => %{"type" => "string"},
              "entries" => %{
                "type" => "array",
                "items" => %{
                  "type" => "object",
                  "additionalProperties" => false,
                  "required" => ["text", "item_ids"],
                  "properties" => %{
                    "text" => %{"type" => "string"},
                    "item_ids" => %{"type" => "array", "items" => %{"type" => "integer"}}
                  }
                }
              }
            }
          }
        },
        "omitted_item_ids" => %{"type" => "array", "items" => %{"type" => "integer"}}
      }
    }
  end

  @doc "User message for a digest: one line block per summarized item."
  def digest_user(date, rows) do
    body =
      Enum.map_join(rows, "\n\n", fn {item, s} ->
        """
        id=#{item.id} | #{item.source}#{if item.number, do: " " <> item.number, else: ""} | \
        relevância=#{s.relevance} | categoria=#{s.category}#{if s.routine, do: " | rotina", else: ""}
        #{s.headline}
        #{s.summary}#{if s.key_date, do: "\nData-chave: " <> s.key_date, else: ""}
        """
      end)

    "Data de publicação: #{date}\nDocumentos (#{length(rows)}):\n\n" <> body
  end
end
