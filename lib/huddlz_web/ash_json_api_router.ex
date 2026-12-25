defmodule HuddlzWeb.AshJsonApiRouter do
  @moduledoc false
  use AshJsonApi.Router,
    domains: [Huddlz.Communities, Huddlz.Accounts, Huddlz.Notifications],
    before_dispatch: {__MODULE__, :before_dispatch, []},
    open_api: "/open_api",
    modify_open_api: {__MODULE__, :modify_open_api, []}

  # AshJsonApi normally gets a PATCH target from the URL. This route carries
  # the membership ID in the JSON:API document instead.
  def before_dispatch(
        %{body_params: %{"data" => %{"id" => id}}} = conn,
        %{resource: Huddlz.Communities.GroupMember, route: %{action: :change_role}}
      )
      when is_binary(id) do
    Ash.PlugHelpers.update_context(conn, &Map.put(&1 || %{}, :membership_id, id))
  end

  def before_dispatch(conn, _route), do: conn

  def modify_open_api(spec, _, _) do
    %{
      spec
      | components:
          Map.put(spec.components || %{}, :securitySchemes, %{
            "bearer" => %OpenApiSpex.SecurityScheme{
              type: "http",
              scheme: "bearer",
              bearerFormat: "JWT"
            }
          }),
        security: [%{"bearer" => []}]
    }
  end
end
