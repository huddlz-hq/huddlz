defimpl AshGraphql.Error, for: AshRateLimiter.LimitExceeded do
  def to_error(_error) do
    message = "Too many requests. Please try again later."

    %{
      message: message,
      short_message: message,
      vars: %{},
      code: "too_many_requests",
      fields: []
    }
  end
end
