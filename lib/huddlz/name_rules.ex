defmodule Huddlz.NameRules do
  @moduledoc """
  What a person's name, a group's name or a huddl's title may not carry.

  Names travel further than the page they were typed on: they open emails and
  notifications that huddlz sends. So none of them carries a link, and nobody
  can name themselves or a group so that it reads as huddlz or its staff.

  Bare domains use a checked-in IANA root-zone snapshot rather than treating every
  dotted name as a link. Refresh the snapshot from
  https://data.iana.org/TLD/tlds-alpha-by-domain.txt when new suffixes are needed.
  Recognition never resolves or visits a submitted address. Disguised advertising
  and ambiguous handles remain matters for moderation.
  """

  @external_resource Path.expand("../../priv/validation/tlds-alpha-by-domain.txt", __DIR__)

  suffixes =
    @external_resource
    |> File.read!()
    |> String.split("\n", trim: true)
    |> Enum.reject(&String.starts_with?(&1, "#"))
    |> Enum.flat_map(fn suffix ->
      ascii = String.downcase(suffix)
      unicode = ascii |> String.to_charlist() |> :idna.decode() |> List.to_string()
      [ascii, unicode]
    end)
    |> Enum.uniq()
    |> Enum.map_join("|", &Regex.escape/1)

  # Things people meet about that happen to be spelled like a web address.
  topics =
    ~S"(?!(?:(?:asp|ado|ml|vb)\.net|socket\.io|fast\.ai)(?![\p{L}\p{M}\p{N}/:-]|\.[\p{L}\p{N}]))"

  label = ~S/[\p{L}\p{N}][\p{L}\p{M}\p{N}-]*/

  domain =
    ~S/(?<![\p{L}\p{M}\p{N}])/ <>
      topics <> ~S/(?:/ <> label <> ~S/\.)+(?:/ <> suffixes <> ~S/)(?![\p{L}\p{M}\p{N}-])/

  explicit_link = ~S"(?:[a-z][a-z0-9+.-]*://|www\.)\S+"
  email = ~S/[^\s@]+@[^\s@]+/

  @without_links Regex.compile!("\\A(?!.*(?:#{explicit_link}|#{domain})).*\\z", "isu")
  @without_contacts Regex.compile!("\\A(?!.*(?:#{explicit_link}|#{domain}|#{email})).*\\z", "isu")

  # A name made of nothing but these words, with one from the first list, says
  # "staff" and nothing else. "Grief Support Circle" says what it is about.
  @staff_words ~w(account accounts admin admins administration administrator administrators
    billing customer help helpdesk moderator moderators payments safety security staff support)
  @passing_words ~w(a alert alerts and care center centre department dept desk huddl huddle huddles
    notice notification notifications official our portal service services site system team the
    trust your)

  @doc "Matches text that carries no link or web address."
  def without_links, do: @without_links

  @doc "Matches text that carries no link, web address or email address."
  def without_contacts, do: @without_contacts

  @doc "Whether a name reads as huddlz itself or as somebody who works for it."
  def looks_like_staff?(name) do
    words = words(name)

    says_huddlz?(words) or says_only_staff?(words)
  end

  # Folds look-alike letters, so 𝐡𝐮𝐝𝐝𝐥𝐳 and hüddlz read as huddlz does.
  defp words(name) do
    name
    |> String.replace("|", "l")
    |> String.normalize(:nfkd)
    |> String.replace(~r/[\p{M}\p{Cf}]/u, "")
    |> String.downcase()
    |> String.split(~r/[^\p{L}\p{N}]+/u, trim: true)
  end

  defp says_huddlz?(words),
    do: Enum.join(words, " ") =~ ~r/hudd[l1i]z|\bh ?u ?d ?d ?[l1i] ?z\b/u

  defp says_only_staff?(words) do
    words =
      words |> Enum.map(&String.replace(&1, ~r/\d+/, "")) |> Enum.reject(&(&1 == ""))

    Enum.any?(words, &(&1 in @staff_words)) and
      Enum.all?(words, &(&1 in @staff_words or &1 in @passing_words))
  end
end
