defmodule HuddlzWeb.Live.Helpers.ParamHelpers do
  @moduledoc """
  Shared `?page=` parsing and paging for LiveViews.
  """

  @doc """
  Parses a `?page=` param, falling back to 1 for anything that isn't a
  positive integer.
  """
  def parse_page(val) when is_binary(val) do
    case Integer.parse(val) do
      {n, _} when n >= 1 -> n
      _ -> 1
    end
  end

  def parse_page(val) when is_integer(val) and val >= 1, do: val
  def parse_page(_), do: 1

  @doc """
  What a page of a list says about the rest of it. A list that is empty, or
  could not be counted, still has one page.
  """
  def page_info(count, page, page_size) do
    count = count || 0

    %{
      total_count: count,
      current_page: page,
      total_pages: max(ceil(count / page_size), 1)
    }
  end
end
