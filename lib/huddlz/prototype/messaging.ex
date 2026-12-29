defmodule Huddlz.Prototype.Messaging do
  @moduledoc """
  PROTOTYPE. Every message, report and decision, kept in memory.

  A message starts as `:checking`. What the rules check says turns it into
  `:sent`, `:ask`, `:blocked`, `:threat` or `:waiting`, and only a sent one is
  ever shown to anyone but its writer. Every change is broadcast on `topic/0`.
  """

  use Agent

  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.HuddlAttendee
  alias Huddlz.Notifications
  alias Huddlz.Prototype
  alias Huddlz.Prototype.{People, RulesCheck}

  require Ash.Query

  @topic "prototype:messaging"
  @empty %{
    posts: [],
    tries: %{},
    reports: [],
    blocks: MapSet.new(),
    kept_out: MapSet.new(),
    staff: [],
    allowed: MapSet.new(),
    log: []
  }
  @tries_before_help 3
  @reports_before_second_read 2

  def topic, do: @topic

  def start_link(_opts) do
    Agent.start_link(
      fn ->
        if Prototype.on?() do
          People.set_the_scene()
          opening()
        else
          @empty
        end
      end,
      name: __MODULE__,
      timeout: 60_000
    )
  end

  def state, do: Agent.get(__MODULE__, & &1)

  def start_over do
    People.set_the_scene()
    change(fn _ -> opening() end)

    Phoenix.PubSub.broadcast(
      Huddlz.PubSub,
      "huddl:#{People.huddl().id}",
      {:huddl_changed, People.huddl().id}
    )
  end

  # ── Writing ─────────────────────────────────────────────────────────

  @doc "Shows the words to their writer at once and has them read."
  def write(huddl, space, %User{} = author, text, opts \\ []) do
    post = %{
      id: Ash.UUID.generate(),
      huddl: huddl_card(huddl),
      space: space,
      author: author,
      organizer?: opts[:organizer?] || false,
      text: text,
      at: DateTime.utc_now(),
      status: :checking,
      second_look?: false,
      rule: nil,
      quote: nil,
      parent: opts[:parent],
      note: opts[:note],
      hidden?: false,
      reach: nil
    }

    change(&%{&1 | posts: &1.posts ++ [post]})
    read(post)
    post.id
  end

  defp read(post) do
    Task.start(fn ->
      answer =
        RulesCheck.run(words(post), post.space, fn ->
          update_post(post.id, &%{&1 | second_look?: true})
        end)

      decide(post, answer)
    end)
  end

  # A question the organizer reworded for everyone is read with its answer.
  defp words(%{note: nil, text: text}), do: text
  defp words(%{note: question, text: text}), do: question <> " " <> text

  defp decide(post, %{verdict: verdict} = answer) do
    found = Map.take(answer, [:rule, :quote])
    key = tries_key(post)

    change(fn state ->
      log(state, post.author, place_name(post.space), words(post), answer)
    end)

    case verdict do
      :send ->
        send_out(post)

      :ask ->
        update_post(post.id, &Map.merge(&1, Map.put(found, :status, :ask)))

      :later ->
        update_post(post.id, &%{&1 | status: :waiting})

      :block ->
        change(&%{&1 | tries: Map.update(&1.tries, key, 1, fn n -> n + 1 end)})
        update_post(post.id, &Map.merge(&1, Map.put(found, :status, :blocked)))

      :alert ->
        update_post(post.id, &Map.merge(&1, Map.put(found, :status, :threat)))
        tell_staff(:now, post, answer)
    end
  end

  defp send_out(post) do
    told = recipients(post)

    update_post(
      post.id,
      &%{&1 | status: :sent, at: DateTime.utc_now(), reach: length(told)}
    )

    change(&%{&1 | tries: Map.delete(&1.tries, tries_key(post))})
    if post.space == :answer and post.note, do: add_note(post)
    tell(post, told)
  end

  defp add_note(answer) do
    note = %{answer | id: Ash.UUID.generate(), space: :note, parent: nil, status: :sent}
    change(&%{&1 | posts: &1.posts ++ [note]})
  end

  @doc "What the writer picks on their own message."
  def choose(id, :send_anyway), do: with_post(id, :ask, &send_out/1)

  def choose(id, :try_again),
    do:
      with_post(
        id,
        :waiting,
        &(update_post(&1.id, fn p -> %{p | status: :checking} end) && read(&1))
      )

  def choose(id, :ask_us) do
    with_post(id, :blocked, fn post ->
      update_post(id, &%{&1 | status: :asked})
      tell_staff(:weekly, post, %{rule: post.rule, quote: post.quote, opinions: []})
    end)
  end

  def choose(id, :drop), do: change(&%{&1 | posts: Enum.reject(&1.posts, fn p -> p.id == id end)})

  def stuck?(state, post), do: Map.get(state.tries, tries_key(post), 0) >= @tries_before_help

  # ── People looking after each other ─────────────────────────────────

  @doc "Hides it for whoever reports it. Enough reports have it read again."
  def report(id, %User{} = by) do
    change(&%{&1 | reports: [%{post_id: id, by: by.id, at: DateTime.utc_now()} | &1.reports]})
    state = state()
    post = post(state, id)

    if post.organizer?,
      do: tell_staff(:weekly, post, %{rule: nil, quote: nil, opinions: [], reported?: true})

    if Enum.count(state.reports, &(&1.post_id == id)) == @reports_before_second_read,
      do: read_again(post)
  end

  # Many reports have the words read again. They never hide it on their own.
  defp read_again(post) do
    Task.start(fn ->
      answer = RulesCheck.run(post.text, post.space)

      change(
        &log(
          &1,
          post.author,
          "Read again after #{@reports_before_second_read} reports",
          post.text,
          answer
        )
      )

      if answer.verdict in [:block, :alert], do: update_post(post.id, &%{&1 | hidden?: true})
    end)
  end

  def take_back_report(id, %User{id: by}),
    do:
      change(
        &%{&1 | reports: Enum.reject(&1.reports, fn r -> r.post_id == id and r.by == by end)}
      )

  def dismiss_reports(id),
    do: change(&%{&1 | reports: Enum.reject(&1.reports, fn r -> r.post_id == id end)})

  def block(%User{id: by}, other_id),
    do: change(&%{&1 | blocks: MapSet.put(&1.blocks, {by, other_id})})

  def unblock(%User{id: by}, other_id),
    do: change(&%{&1 | blocks: MapSet.delete(&1.blocks, {by, other_id})})

  def hide(id), do: update_post(id, &%{&1 | hidden?: true})
  def unhide(id), do: update_post(id, &%{&1 | hidden?: false})

  @doc "Takes away the spot and the membership, and refuses both from then on."
  def keep_out(huddl, %User{} = person, %User{} = organizer) do
    change(&%{&1 | kept_out: MapSet.put(&1.kept_out, {huddl.group_id, person.id})})

    HuddlAttendee
    |> Ash.Query.filter(user_id == ^person.id and huddl.group_id == ^huddl.group_id)
    |> Ash.Query.load(:huddl)
    |> Ash.read!(authorize?: false)
    |> Enum.each(&Communities.cancel_rsvp_huddl(&1.huddl, actor: person))

    Communities.remove_member(huddl.group_id, person.id, actor: organizer)
    change(& &1)
  end

  def let_back_in(group_id, person_id),
    do: change(&%{&1 | kept_out: MapSet.delete(&1.kept_out, {group_id, person_id})})

  def kept_out?(state \\ state(), group_id, person_id),
    do: MapSet.member?(state.kept_out, {group_id, person_id})

  # ── huddlz staff ────────────────────────────────────────────────────

  @doc "A new group or huddl whose writer is stuck."
  def ask_staff_to_publish(%User{} = author, place, text, rule, quote) do
    tell_staff(
      :weekly,
      %{id: nil, author: author, text: text, space: place, huddl: nil},
      %{rule: rule, quote: quote, opinions: []}
    )
  end

  def allowed?(text), do: MapSet.member?(state().allowed, text)

  @doc "`:keep` leaves it blocked, `:release` sends or allows it after all."
  def staff_decide(item_id, decision) do
    item = Enum.find(state().staff, &(&1.id == item_id))

    change(fn state ->
      staff =
        Enum.map(state.staff, &if(&1.id == item_id, do: %{&1 | decided: decision}, else: &1))

      %{state | staff: staff}
    end)

    case {decision, item.post_id && post(state(), item.post_id)} do
      {:release, %{status: status} = post} when status in [:threat, :asked] -> send_out(post)
      {:release, nil} -> change(&%{&1 | allowed: MapSet.put(&1.allowed, item.text)})
      {:remove, %{} = post} -> hide(post.id)
      _ -> :ok
    end
  end

  defp tell_staff(urgency, post, answer) do
    item = %{
      id: Ash.UUID.generate(),
      urgency: urgency,
      post_id: post.id,
      who: post.author,
      place: place_name(post.space),
      huddl: post.huddl,
      text: post.text,
      rule: answer.rule,
      quote: answer.quote,
      reported?: answer[:reported?] || false,
      at: DateTime.utc_now(),
      decided: nil
    }

    change(&%{&1 | staff: [item | &1.staff]})

    if urgency == :now do
      for admin <- admins() do
        Notifications.deliver(admin, :staff_alert, %{
          "who" => post.author.display_name,
          "place" => String.downcase(item.place),
          "rule" => answer.rule,
          "text" => post.text
        })
      end
    end
  end

  defp admins,
    do: User |> Ash.Query.filter(role == :admin) |> Ash.read!(authorize?: false)

  # ── Telling people ──────────────────────────────────────────────────

  defp recipients(%{space: :update} = post), do: going(post.huddl.id, post.author.id)
  defp recipients(%{space: :question} = post), do: organizers(post.huddl.group_id)

  defp recipients(%{space: :answer} = post),
    do: [post(state(), post.parent).author]

  defp recipients(_note_or_chat), do: []

  defp tell(post, people) do
    trigger = %{update: :organizer_update, question: :question_asked, answer: :question_answered}

    for person <- people do
      Notifications.deliver(person, trigger[post.space], %{
        "huddl_id" => post.huddl.id,
        "huddl_title" => post.huddl.title,
        "group_name" => post.huddl.group_name,
        "group_slug" => post.huddl.group_slug,
        "from" => post.author.display_name,
        "text" => post.text
      })
    end
  end

  def going(huddl_id, except \\ nil) do
    HuddlAttendee
    |> Ash.Query.filter(huddl_id == ^huddl_id and is_nil(waitlisted_at))
    |> Ash.Query.load(:user)
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.user)
    |> Enum.reject(&(&1.id == except))
  end

  def organizers(group_id) do
    Huddlz.Communities.GroupMember
    |> Ash.Query.filter(group_id == ^group_id and role in [:owner, :organizer])
    |> Ash.Query.load(:user)
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.user)
  end

  # ── State ───────────────────────────────────────────────────────────

  def post(state, id), do: Enum.find(state.posts, &(&1.id == id))

  @doc "Keeps what the check decided about a new group or huddl."
  def note_decision(%User{} = author, place, text, answer),
    do: change(&log(&1, author, place_name(place), text, answer))

  defp with_post(id, status, fun) do
    case post(state(), id) do
      %{status: ^status} = post -> fun.(post)
      _ -> :ok
    end
  end

  defp update_post(id, fun),
    do:
      change(&%{&1 | posts: Enum.map(&1.posts, fn p -> if p.id == id, do: fun.(p), else: p end)})

  defp change(fun) do
    Agent.update(__MODULE__, fun)
    Phoenix.PubSub.broadcast(Huddlz.PubSub, @topic, :messages_changed)
  end

  defp log(state, author, place, text, answer) do
    entry = %{
      at: DateTime.utc_now(),
      who: author.display_name,
      place: place,
      text: text,
      verdict: answer.verdict,
      opinions: answer.opinions
    }

    %{state | log: Enum.take([entry | state.log], 30)}
  end

  defp tries_key(post), do: {post.author.id, post.huddl.id, post.space}

  def place_name(:update), do: "Update"
  def place_name(:note), do: "Note"
  def place_name(:question), do: "Question"
  def place_name(:answer), do: "Answer"
  def place_name(:chat), do: "Chat message"
  def place_name(:group), do: "New group"
  def place_name(:huddl), do: "New huddl"

  defp huddl_card(huddl) do
    %{
      id: huddl.id,
      title: huddl.title,
      group_id: huddl.group_id,
      group_name: huddl.group.name,
      group_slug: huddl.group.slug
    }
  end

  # ── What has already been said when it starts ───────────────────────

  defp opening do
    huddl = People.huddl()
    people = Map.new(People.cast(), &{&1.key, &1.user})

    said = fn space, who, minutes_ago, text, extra ->
      Map.merge(
        %{
          id: Ash.UUID.generate(),
          huddl: huddl_card(huddl),
          space: space,
          author: people[who],
          organizer?: who == "maya",
          text: text,
          at: DateTime.add(DateTime.utc_now(), -minutes_ago, :minute),
          status: :sent,
          second_look?: false,
          rule: nil,
          quote: nil,
          parent: nil,
          note: nil,
          hidden?: false,
          reach: 3
        },
        extra
      )
    end

    question = Ash.UUID.generate()

    posts = [
      said.(:update, "maya", 2900, "We have a third table, so there's room to spread out.", %{}),
      said.(
        :update,
        "maya",
        380,
        "Use the side door after 6, the front one locks. Coffee is on us.",
        %{}
      ),
      said.(
        :note,
        "maya",
        4300,
        "New to Catan? Sit at the first table and we'll teach you.",
        %{}
      ),
      said.(:question, "sam", 1500, "Is there step-free access?", %{id: question}),
      said.(
        :answer,
        "maya",
        1460,
        "Yes, the side door has a ramp and the room is on the ground floor.",
        %{parent: question}
      ),
      said.(:question, "jo", 95, "Can I bring my daughter? She's 12 and beats all of us.", %{}),
      said.(:chat, "theo", 210, "Bringing my own dice, the library ones are cursed.", %{}),
      said.(:chat, "rosa", 180, "Anyone coming from downtown? I have two seats.", %{}),
      said.(:chat, "maya", 175, "I'll be there from 5:30 if you want to help set up.", %{})
    ]

    %{@empty | posts: posts}
  end
end
