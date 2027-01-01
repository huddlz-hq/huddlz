defmodule Huddlz.Accounts.Stickers.Words do
  @moduledoc """
  What each sticker is called and what it says about you. A rung without words
  of its own says its number. Huddlz are ones a person RSVPd to, so nothing
  here claims they were in the room.
  """

  @type sticker :: %{
          :measure => atom(),
          :number => pos_integer(),
          :year => integer() | nil,
          optional(any()) => any()
        }

  @doc "A sticker's name, such as \"Touched grass\"."
  @spec name(sticker()) :: String.t()
  def name(%{measure: measure, number: number, year: year}),
    do: measure |> words(number, year) |> elem(0)

  @doc "The line under the name."
  @spec line(sticker()) :: String.t()
  def line(%{measure: measure, number: number, year: year}),
    do: measure |> words(number, year) |> elem(1)

  @doc "A number as people write it: 1,500."
  def count(number),
    do: number |> Integer.to_string() |> String.replace(~r/\B(?=(\d{3})+$)/, ",")

  defp words(:class, _, year),
    do: {"Class of #{year}", "You joined in #{year}. Nobody can get this one later."}

  defp words(:years, 1, _), do: {"One lap", "One year on huddlz. One trip around the sun."}
  defp words(:years, 2, _), do: {"2 laps", "Two years on huddlz. Still not dizzy."}

  defp words(:years, 5, _),
    do: {"5 laps", "Five years on huddlz. You know where the good chairs are."}

  defp words(:years, 10, _), do: {"10 laps", "Ten years on huddlz. You've outlasted most apps."}

  defp words(:years, 20, _),
    do: {"20 laps", "Twenty years on huddlz. You should be in the museum."}

  defp words(:years, n, _), do: {"#{n} laps", "#{n} years on huddlz. That's a lot of sun."}

  defp words(:huddlz, 1, _), do: {"Left the house", "Your first huddl."}
  defp words(:huddlz, 5, _), do: {"Has plans", "5 huddlz. Look at you with a calendar."}

  defp words(:huddlz, 10, _),
    do: {"Touched grass", "10 huddlz. Some of them may even have been outside."}

  defp words(:huddlz, 25, _),
    do: {"Social butterfly", "25 huddlz. You talk to strangers on purpose."}

  defp words(:huddlz, 50, _), do: {"Me again", "50 huddlz. They've stopped asking your name."}

  defp words(:huddlz, 100, _),
    do: {"Basically furniture", "100 huddlz. There's a chair with your shape in it."}

  defp words(:huddlz, 250, _),
    do: {"Local celebrity", "250 huddlz. People wave at you in the grocery store."}

  defp words(:huddlz, 500, _),
    do: {"Holding up the roof", "500 huddlz. Please don't stop, it would fall."}

  defp words(:huddlz, 1000, _),
    do: {"Statue pending", "1,000 huddlz. There should be a statue. For now, a sticker."}

  defp words(:huddlz, 5000, _),
    do: {"5,000 huddlz", "5,000 huddlz. The statue has its own parking space."}

  defp words(:huddlz, 10_000, _),
    do: {"10,000 huddlz", "10,000 huddlz. You can see the statue from space."}

  defp words(:huddlz, n, _),
    do: {"#{count(n)} huddlz", "#{count(n)} huddlz. The statue keeps getting taller."}

  defp words(:huddlz_in_year, 12, year),
    do: {"Once a month, #{year}", "12 huddlz in #{year}. That's a habit now."}

  defp words(:huddlz_in_year, 52, year),
    do: {"Once a week, #{year}", "52 huddlz in #{year}. Your punch card is full."}

  defp words(:huddlz_in_year, 100, year),
    do: {"Booked solid, #{year}", "100 huddlz in #{year}. You've read none of these books."}

  defp words(:huddlz_in_year, 200, year),
    do: {"Lives out of a bag, #{year}", "200 huddlz in #{year}. There's a toothbrush in there."}

  defp words(:huddlz_in_year, 300, year),
    do: {"Never home, #{year}", "300 huddlz in #{year}. Your plants have questions."}

  defp words(:groups, 1, _), do: {"One of us", "Your first group."}

  defp words(:groups, 3, _),
    do: {"Group chat problem", "3 groups. Your phone is hot to the touch."}

  defp words(:groups, 10, _), do: {"Octopus", "10 groups. You've run out of arms."}
  defp words(:groups, n, _), do: {"#{n} groups", "#{n} groups. Even the octopus is impressed."}

  defp words(:started, 1, _), do: {"Started something", "You have a group of your own."}

  defp words(:started, n, _),
    do: {"Started #{n} things", "#{n} groups of your own. Somebody hide the matches."}

  defp words(:organized, 1, _), do: {"Ordered the pizza", "The first huddl you organized."}

  defp words(:organized, 10, _),
    do: {"Herds cats", "You organized 10 huddlz. Some people were even on time."}

  defp words(:organized, 25, _),
    do: {"Has the keys", "You organized 25 huddlz. You know where the light switches are."}

  defp words(:organized, 100, _),
    do: {"Mayor", "You organized 100 huddlz. You'd win the election."}

  defp words(:organized, n, _),
    do: {"#{count(n)} organized", "You organized #{count(n)} huddlz. The town runs on you."}

  defp words(:full_house, 1, _),
    do: {"Full house", "A huddl you organized filled up. Bring more chairs."}

  defp words(:full_house, n, _),
    do: {"#{n} full houses", "#{n} huddlz you organized filled up. Get a bigger room."}

  defp words(:one_day, 2, _), do: {"Double feature", "2 huddlz in one day."}
  defp words(:one_day, 3, _), do: {"Hat trick", "3 huddlz in one day."}

  defp words(:one_day, n, _),
    do: {"#{n} in one day", "#{n} huddlz in one day. Please drink some water."}

  defp words(:one_group, 10, _), do: {"The usual", "10 huddlz with the same group."}

  defp words(:one_group, n, _),
    do:
      {"The usual, #{count(n)} times",
       "#{count(n)} huddlz with the same group. They save you a seat."}

  defp words(:first_in, 1, _), do: {"First!", "You were the first to RSVP."}

  defp words(:first_in, n, _),
    do: {"First! #{n} times", "First to RSVP, #{n} times over. Do you live in here?"}

  defp words(:off_the_bench, 1, _), do: {"Off the bench", "You got in from a waitlist."}

  defp words(:off_the_bench, n, _),
    do: {"Off the bench, #{n} times", "You got in from #{n} waitlists. Patience pays."}

  defp words(:places, 5, _), do: {"Tourist", "huddlz at 5 different places."}

  defp words(:places, n, _),
    do: {"#{n} places", "huddlz at #{n} different places. Send a postcard."}

  defp words(:online, 5, _), do: {"Pajama bottoms", "5 online huddlz. Nobody saw."}

  defp words(:online, n, _),
    do: {"#{count(n)} online", "#{count(n)} online huddlz. Those pajamas have earned a wash."}
end
