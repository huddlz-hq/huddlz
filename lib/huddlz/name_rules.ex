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

  As a validation it takes the `:attribute` and what to `:refuse`: `:links`,
  `:contacts` (links and email addresses) or `:staff`.

      validate {Huddlz.NameRules, attribute: :name, refuse: [:links, :staff]} do
        where changing(:name)
      end
  """
  use Ash.Resource.Validation

  import Ash.Expr

  alias Ash.Error.Changes.InvalidAttribute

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
    ~S"(?!(?:(?:asp|ado|ml|vb)\.net|socket\.io|fast\.ai)(?![\p{L}\p{M}\p{N}-]|/|[.:?#][\p{L}\p{N}]))"

  label = ~S/[\p{L}\p{N}][\p{L}\p{M}\p{N}-]*/
  domain = ~S/(?:/ <> label <> ~S/\.)+(?:/ <> suffixes <> ~S/)(?![\p{L}\p{M}\p{N}-])/
  not_a_topic = ~S/(?<![\p{L}\p{M}\p{N}])/ <> topics <> domain

  explicit_link = ~S"(?:[a-z][a-z0-9+.-]*://|www\.)\S+"
  email = ~S/[^\s@]+@[^\s@]+/

  @without_links Regex.compile!("\\A(?!.*(?:#{explicit_link}|#{not_a_topic})).*\\z", "isu")
  @without_contacts Regex.compile!("\\A(?!.*(?:#{explicit_link}|#{domain}|#{email})).*\\z", "isu")

  # A name made of nothing but these words, with one from the first list, says
  # "staff" and nothing else. "Grief Support Circle" says what it is about.
  @staff_words ~w(account accounts admin admins administration administrator administrators
    billing customer help helpdesk moderator moderators payments safety security staff support)
  @passing_words ~w(a alert alerts and care center centre department dept desk huddl huddle huddles
    notice notification notifications official our portal service services site system team the
    trust your)

  # As long as any of these names may be, in code points, as their own length rules
  # count. Anything longer is refused for its length, and reading all of a very long
  # paste would take minutes.
  @longest 200

  @impl true
  def validate(changeset, opts, _context) do
    name = Ash.Changeset.get_attribute(changeset, opts[:attribute])

    case refusal(name, opts) do
      nil -> :ok
      message -> {:error, InvalidAttribute.exception(details(name, message, opts))}
    end
  end

  # Only the database knows whether an atomic update changes the name, so what's
  # wrong with it is raised there, once the validation's `where` holds.
  @impl true
  def atomic(changeset, opts, context) do
    with {:ok, name} <- Keyword.fetch(changeset.atomics, opts[:attribute]),
         message when is_binary(message) <- refusal(name, opts) do
      {:atomic, [opts[:attribute]], expr(true),
       expr(error(^InvalidAttribute, ^Map.new(details(name, message, opts))))}
    else
      :error -> validate(changeset, opts, context)
      nil -> :ok
    end
  end

  defp details(name, message, opts),
    do: [field: opts[:attribute], value: to_string(name), message: message]

  defp refusal(name, opts) do
    name =
      name
      |> to_string()
      |> Stream.unfold(&String.next_codepoint/1)
      |> Enum.take(@longest)
      |> Enum.join()

    Enum.find_value(opts[:refuse], &(refused?(&1, name) && message(&1, opts[:attribute])))
  end

  defp refused?(:links, name), do: not (name =~ @without_links)
  defp refused?(:contacts, name), do: not (name =~ @without_contacts)
  defp refused?(:staff, name), do: says_huddlz?(name) or says_only_staff?(name)

  defp message(:links, attribute), do: "Leave links and web addresses out of the #{attribute}."
  defp message(:contacts, _name), do: "Choose a display name without links or email addresses."

  defp message(:staff, _name),
    do: "Choose a name that doesn't look like it comes from huddlz or its staff."

  defp says_huddlz?(name) do
    words = name |> String.replace("|", "l") |> words() |> Enum.join(" ")
    words =~ ~r/hudd[l1i]z|\bh ?u ?d ?d ?[l1i] ?z\b/u
  end

  defp says_only_staff?(name) do
    words =
      name |> words() |> Enum.map(&String.replace(&1, ~r/\d/, "")) |> Enum.reject(&(&1 == ""))

    Enum.any?(words, &(&1 in @staff_words)) and
      Enum.all?(words, &(&1 in @staff_words or &1 in @passing_words))
  end

  # Folds look-alike letters, so 𝐡𝐮𝐝𝐝𝐥𝐳 and hüddlz read as huddlz does.
  defp words(name) do
    name
    |> String.normalize(:nfkd)
    |> String.replace(~r/[\p{M}\p{Cf}]/u, "")
    |> String.downcase()
    |> String.split(~r/[^\p{L}\p{N}]+/u, trim: true)
  end
end
