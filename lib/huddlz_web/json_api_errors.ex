defimpl AshJsonApi.ToJsonApiError, for: Ash.Error.Query.UnsortableField do
  def to_json_api_error(error) do
    %AshJsonApi.Error{
      id: Ash.UUID.generate(),
      status_code: 400,
      code: "invalid_sort",
      title: "InvalidSort",
      detail: "Invalid sort field: #{error.field}",
      source_parameter: "sort",
      meta: %{}
    }
  end
end
