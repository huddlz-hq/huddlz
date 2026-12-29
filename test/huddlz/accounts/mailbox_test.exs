defmodule Huddlz.Accounts.MailboxTest do
  use ExUnit.Case, async: true

  alias Huddlz.Accounts.Mailbox

  test "spellings that reach one inbox read the same" do
    for {address, inbox} <- [
          {"Maya@Example.com", "maya@example.com"},
          {"maya+huddlz@example.com", "maya@example.com"},
          {"maya+a+b@example.com", "maya@example.com"},
          {"m.a.y.a+huddlz@gmail.com", "maya@gmail.com"},
          {"maya@googlemail.com", "maya@gmail.com"},
          {Ash.CiString.new("MAYA+x@example.com"), "maya@example.com"}
        ] do
      assert Mailbox.of(address) == inbox
    end
  end

  test "dots and a leading plus are part of the name where providers treat them so" do
    assert Mailbox.of("m.aya@example.com") == "m.aya@example.com"
    assert Mailbox.of("+maya@example.com") == "+maya@example.com"
  end
end
