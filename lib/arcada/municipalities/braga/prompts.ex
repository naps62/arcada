defmodule Arcada.Municipalities.Braga.Prompts do
  @moduledoc """
  Prompts and JSON schemas for the Braga pipeline: a per-item summary with a
  relevance triage, then one daily digest over those summaries. Bump
  `version/0` whenever either changes so stored rows record what produced them.
  """

  @version "2026-12-15.5"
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

  Título: 6 a 12 palavras que digam sozinhas o que acontece e onde (rua, freguesia ou \
  lugar) ou de que processo se trata, para que dois avisos parecidos tenham títulos \
  diferentes. Não uses títulos genéricos como "Discussão pública sobre alteração de licença".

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

  Categoria: urbanismo para loteamentos, licenças de obras e edificação, discussão \
  pública de planos e projetos; obras para empreitadas e obras públicas; mobilidade para \
  trânsito, estacionamento e transportes; regulamentos para regulamentos e taxas \
  municipais; pessoal para concursos e designações; "outro" só se nada encaixar.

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

  @headline_system """
  És o editor do boletim diário "O que se passa em Braga", em português do dia-a-dia. \
  Recebes os títulos dos assuntos que a Câmara Municipal de Braga publicou num dia. \
  Escreve o título do boletim: no máximo 12 palavras, que digam o assunto mais \
  importante do dia, sobre um só assunto (não enumeres vários), sem data e sem nomes de pessoas. Usa só o que está nos títulos.
  """

  def headline_system, do: @headline_system

  # Flat on purpose: small local models break nested structures.
  def headline_schema do
    %{
      "type" => "object",
      "additionalProperties" => false,
      "required" => ["title"],
      "properties" => %{
        "title" => %{"type" => "string"}
      }
    }
  end

  @doc "User message for the digest title: one headline per section entry."
  def headline_user(date, sections) do
    lines =
      for sec <- sections do
        heads = Enum.map_join(sec["entries"], "\n", &("- " <> to_string(&1["headline"])))
        sec["title"] <> ":\n" <> heads
      end

    "Data: #{date}\n\n" <> Enum.join(lines, "\n\n")
  end
end
