defmodule Huddlz.Mailer do
  use Swoosh.Mailer, otp_app: :huddlz

  # Providers can echo the submitted message in an error body. Oban records
  # the returned reason on each failed attempt, including after a restart.
  def deliver(email, config) do
    case super(email, config) do
      {:error, {status, _body}} when is_integer(status) -> {:error, {:mail_provider, status}}
      {:error, reason} when is_atom(reason) -> {:error, reason}
      {:error, %type{}} -> {:error, type}
      {:error, _reason} -> {:error, :mail_delivery_failed}
      success -> success
    end
  rescue
    error -> {:error, error.__struct__}
  end

  @doc """
  Default `{name, address}` tuple for outbound email senders.

  Reads `:huddlz, :email` config and falls back to safe defaults so dev/test
  environments work without configuration.
  """
  @spec from() :: {String.t(), String.t()}
  def from do
    config = Application.get_env(:huddlz, :email, [])
    name = config[:from_name] || "huddlz support"
    address = config[:from_address] || "support@huddlz.com"
    {name, address}
  end
end
