defmodule Huddlz.Outside.Look do
  @moduledoc """
  What a character looks like, picked from a few choices. There is nothing to
  write or upload, so there is nothing to check before others see it.
  """

  use Ash.Resource, otp_app: :huddlz, data_layer: :embedded

  @skins ~w(#f3c7a6 #e3a878 #c98a5a #a06a42 #7a4a2c #4f2f1c)
  @hairs [
    black: "#1d1310",
    brown: "#5a3420",
    blond: "#d9a14a",
    red: "#a63a1e",
    gray: "#d8d0c4",
    pink: "#ff7ab8",
    blue: "#2747d9"
  ]
  @clothes [
    teal: "#18cbd4",
    red: "#ff4b3e",
    orange: "#ff8a1f",
    yellow: "#ffd21f",
    green: "#0f7a52",
    blue: "#2747d9",
    purple: "#7b45d6",
    pink: "#ff7ab8",
    white: "#ffffff",
    black: "#1b1503"
  ]
  # The number is the one assets/js/plaza/crowd.mjs draws.
  @cuts [short: 0, curly: 1, long: 2, bun: 3, cap: 4]

  actions do
    default_accept [:skin, :cut, :hair, :top, :bottoms, :dress]
    defaults [:read, :destroy, :create, :update]
  end

  attributes do
    attribute :skin, :integer do
      allow_nil? false
      default 3
      constraints min: 1, max: length(@skins)
    end

    attribute :cut, :atom do
      allow_nil? false
      default :cap
      constraints one_of: Keyword.keys(@cuts)
    end

    attribute :hair, :atom do
      allow_nil? false
      default :black
      constraints one_of: Keyword.keys(@hairs)
    end

    attribute :top, :atom do
      allow_nil? false
      default :teal
      constraints one_of: Keyword.keys(@clothes)
    end

    attribute :bottoms, :atom do
      allow_nil? false
      default :black
      constraints one_of: Keyword.keys(@clothes)
    end

    attribute :dress, :boolean, allow_nil?: false, default: false
  end

  @doc "The colors and shapes to pick from, as `{choice, color or shape}`."
  def skins, do: Enum.with_index(@skins, fn color, index -> {index + 1, color} end)
  def hairs, do: @hairs
  def clothes, do: @clothes
  def cuts, do: @cuts

  @doc "The look as the model draws it."
  def drawn(%__MODULE__{} = look) do
    %{
      skin: Enum.at(@skins, look.skin - 1),
      style: @cuts[look.cut],
      hair: @hairs[look.hair],
      coat: @clothes[look.top],
      legs: @clothes[look.bottoms],
      flare: if(look.dress, do: 0.55, else: 0)
    }
  end
end
