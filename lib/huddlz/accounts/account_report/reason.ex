defmodule Huddlz.Accounts.AccountReport.Reason do
  @moduledoc "What a reporter says is wrong with an account, or with a message in a chat."
  use Ash.Type.Enum,
    values: [
      threat: [
        label: "Threat or safety",
        description:
          "Someone could get hurt, or a child is at risk. In danger now? Call emergency services."
      ],
      harassment: [
        label: "Harassment or hate",
        description: "Insults, bullying, or going after someone for who they are."
      ],
      spam: [
        label: "Spam or scam",
        description: "Advertising, fake links, or asking for money or passwords."
      ],
      other: [
        label: "Something else",
        description: "Anything else that doesn't belong here."
      ]
    ]

  @doc "Whether huddlz staff hear about a message reported as this, whoever wrote it."
  def for_staff?(reason), do: reason in [:threat, :spam]

  def graphql_type(_), do: :account_report_reason
end
