defmodule Huddlz.Storage.S3Test do
  use ExUnit.Case, async: false
  import Plug.Conn

  alias Huddlz.Storage.S3

  test "a picture URL stays on the application and storage reads are signed" do
    storage = Application.fetch_env!(:huddlz, :storage)
    options = Req.default_options()

    on_exit(fn ->
      Application.put_env(:huddlz, :storage, storage)
      Req.default_options(options)
    end)

    Application.put_env(:huddlz, :storage, Keyword.put(storage, :bucket, "test-pictures"))

    Req.default_options(
      plug: {Req.Test, __MODULE__},
      aws_sigv4: [access_key_id: "picture-test", secret_access_key: "test-only"]
    )

    path = "/uploads/profile_pictures/person/avatar.jpg"
    bytes = File.read!("test/fixtures/test_image.jpg")

    Req.Test.stub(__MODULE__, fn conn ->
      assert conn.method == "GET"
      assert String.ends_with?(conn.request_path, path)
      assert [signature] = get_req_header(conn, "authorization")
      assert signature =~ "AWS4-HMAC-SHA256 Credential=picture-test/"
      conn |> put_resp_content_type("image/jpeg") |> send_resp(200, bytes)
    end)

    assert S3.url(path) == path
    assert S3.read(path) == {:ok, bytes}
  end
end
