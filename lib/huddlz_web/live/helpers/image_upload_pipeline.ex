defmodule HuddlzWeb.Live.Helpers.ImageUploadPipeline do
  @moduledoc """
  The cover picker of the huddl and group forms. A chosen file is uploaded at
  once and prepared as a pending cover before the form is saved:

    1. When the bytes have arrived, the file is copied aside and the entry is
       kept, so the browser's own preview stays in the slot, and the cover is
       prepared off the LiveView process with `start_async/3`, so the form
       stays usable.
    2. When that finishes (`finish/2`, from `handle_async/3` under
       `:prepare_cover`), the entry is dropped and the pending image id and
       preview URL are assigned, or the error is.
    3. On re-upload or cancel, the previous pending image is soft-deleted.
    4. The form's create or update action attaches the pending cover when it is
       saved (`submit_with_cover/2`, `submit_edit/2`).

  The storage module can be swapped per module through the
  `:image_storage_overrides` application env (a map from module to
  module), which the browser suite uses to slow preparation down.
  """

  import Phoenix.Component, only: [assign: 2, assign: 3, to_form: 1]

  import Phoenix.LiveView,
    only: [cancel_upload: 3, consume_uploaded_entries: 3, put_flash: 3, start_async: 3]

  import HuddlzWeb.Live.Helpers.UploadHelpers,
    only: [allow_image_upload: 3, format_upload_error: 1]

  alias Huddlz.Communities
  alias Huddlz.Communities.GroupImage
  alias Huddlz.Storage.GroupImages
  alias Huddlz.Storage.HuddlCoverImages
  alias HuddlzWeb.FormFocus

  require Logger

  @doc """
  Take covers under `name`, `:group_image` or `:huddl_cover_image`, for the
  group a cover belongs to. A group that is being created has no id yet.
  """
  def allow_cover(socket, name, group_id \\ nil) do
    socket
    |> assign(
      cover_upload: {name, group_id},
      image_error: nil,
      pending_image_id: nil,
      pending_preview_url: nil,
      upload_processing: false
    )
    |> allow_image_upload(name, fn
      _name, %{done?: true}, socket -> {:noreply, start(socket)}
      _name, _entry, socket -> {:noreply, socket}
    end)
  end

  defp start(socket) do
    socket = discard(socket)
    {name, group_id} = socket.assigns.cover_upload
    actor = socket.assigns.current_user

    copies =
      consume_uploaded_entries(socket, name, fn %{path: path}, entry ->
        copy =
          Path.join(System.tmp_dir!(), "cover-#{entry.uuid}#{Path.extname(entry.client_name)}")

        File.cp!(path, copy)
        {:postpone, {copy, entry}}
      end)

    case copies do
      [{copy, entry}] ->
        socket
        |> assign(upload_processing: true, image_error: nil)
        |> start_async(:prepare_cover, fn -> prepare(copy, entry, actor, name, group_id) end)

      [] ->
        socket
    end
  end

  @doc "Apply the prepared cover, or the error, and drop the kept entry."
  def finish(socket, result) do
    {name, _group_id} = socket.assigns.cover_upload
    consume_uploaded_entries(socket, name, fn _meta, _entry -> {:ok, :done} end)

    socket = assign(socket, :upload_processing, false)

    case result do
      {:ok, {:success, image_id, thumbnail_path}} ->
        assign(socket,
          pending_image_id: image_id,
          pending_preview_url: storage(name).url(thumbnail_path),
          image_error: nil
        )

      {:ok, {:error, reason}} ->
        assign(socket, :image_error, format_upload_error(reason))

      {:exit, _reason} ->
        assign(socket, :image_error, format_upload_error(:failed))
    end
  end

  @doc """
  Cancel entries the browser rules refused, so the slot can take another
  file. Called from the form's validate event.
  """
  def drop_invalid_entries(socket) do
    {name, _group_id} = socket.assigns.cover_upload
    upload = socket.assigns.uploads[name]

    Enum.reduce(upload.entries, socket, fn entry, socket ->
      if entry.valid?, do: socket, else: cancel_upload(socket, name, entry.ref)
    end)
  end

  @doc "Submit an edit with the pending cover selected by this LiveView."
  def submit_edit(%{assigns: %{image_error: message}}, _params) when is_binary(message),
    do: {:upload_error, message}

  def submit_edit(socket, params) do
    submit_with_cover(socket, params)
  end

  @doc "Pass the server-selected cover to the parent save transaction."
  def submit_with_cover(%{assigns: %{upload_processing: true}}, _params),
    do: {:upload_error, "Wait for the cover to finish uploading."}

  def submit_with_cover(socket, params) do
    pending_image_id = socket.assigns.pending_image_id

    socket.assigns.form.source
    |> AshPhoenix.Form.update_options(
      &Keyword.put(&1, :private_arguments, %{pending_image_id: pending_image_id})
    )
    |> AshPhoenix.Form.submit(params: params)
  end

  @doc "Refresh the saved cover after a failed submit while retaining the edit form."
  def refresh_saved_cover(socket, parent, loads) do
    case Ash.load(socket.assigns[parent], loads, actor: socket.assigns.current_user) do
      # The open huddl form still needs its group if it was archived during the edit.
      {:ok, %{group: nil}} -> socket
      {:ok, refreshed} -> assign(socket, parent, refreshed)
      {:error, _} -> socket
    end
  end

  @doc "Show why a submit was refused, on the form whose DOM id is `form_id` and in its cover slot."
  def save_failed(socket, {:upload_error, message}, _form_id),
    do: put_flash(socket, :error, message)

  def save_failed(socket, {:error, form}, form_id) do
    {cover_error, message} =
      case AshPhoenix.Form.errors(form, format: :simple) do
        [] ->
          {nil, "Changes could not be saved."}

        errors ->
          cover_error = errors[:pending_image_id]

          {cover_error, cover_error || refusal(errors)}
      end

    socket
    |> assign(form: to_form(form), image_error: cover_error)
    |> put_flash(:error, message)
    |> FormFocus.first_error(form_id)
  end

  # The fields show their own errors. A refusal in full sentences, such as the
  # group closing meanwhile, may have no field to show it.
  defp refusal(errors) do
    Enum.find_value(
      errors,
      "Something needs fixing. Check the highlighted fields.",
      fn {_field, message} -> message =~ ~r/^[A-Z].*\.$/s && message end
    )
  end

  @doc "Show the published cover when a form error leaves a replacement pending for retry."
  def edit_cover_error(nil, %{source: %{just_submitted?: true}}, pending_id)
      when not is_nil(pending_id),
      do: "The replacement is still pending. Correct the form and save again."

  def edit_cover_error(image_error, _form, _pending_id), do: image_error

  @doc "Soft-delete any pending image attached to the socket and clear the preview assigns."
  def discard(%{assigns: %{pending_image_id: nil}} = socket), do: socket

  def discard(%{assigns: %{cover_upload: {name, _group_id}}} = socket) do
    delete_pending(name, socket.assigns.pending_image_id, socket.assigns.current_user)
    assign(socket, pending_image_id: nil, pending_preview_url: nil)
  end

  defp prepare(copy, entry, actor, name, group_id) do
    storage = storage(name)

    with {:ok, metadata} <- storage.store_pending(copy, entry.client_name, entry.client_type) do
      persist_pending(metadata, actor, entry, name, group_id)
    end
  after
    File.rm(copy)
  end

  defp persist_pending(metadata, actor, entry, name, group_id) do
    attributes = %{
      filename: entry.client_name,
      content_type: entry.client_type,
      size_bytes: metadata.size_bytes,
      storage_path: metadata.storage_path,
      thumbnail_path: metadata.thumbnail_path
    }

    case create_pending(name, group_id, attributes, actor) do
      {:ok, image} ->
        {:success, image.id, metadata.thumbnail_path}

      {:error, reason} ->
        delete_stored_cover(storage(name), metadata)
        {:error, reason}
    end
  rescue
    error ->
      delete_stored_cover(storage(name), metadata)
      reraise error, __STACKTRACE__
  end

  defp delete_stored_cover(storage, metadata) do
    Enum.each([metadata.storage_path, metadata.thumbnail_path], fn path ->
      case storage.delete(path) do
        :ok ->
          :ok

        {:error, reason} ->
          Logger.warning("Failed to delete unpublished cover #{path}: #{inspect(reason)}")
      end
    end)
  end

  defp create_pending(:group_image, group_id, attributes, actor) do
    attributes
    |> Map.put(:group_id, group_id)
    |> Communities.create_pending_group_image(actor: actor)
  end

  defp create_pending(:huddl_cover_image, group_id, attributes, actor),
    do: Communities.create_pending_huddl_cover_image(group_id, attributes, actor: actor)

  # A cover that has been attached meanwhile is no longer pending, and stays.
  defp delete_pending(:group_image, image_id, actor) do
    with {:ok, %{group_id: nil} = image} <- Ash.get(GroupImage, image_id),
         do: Communities.soft_delete_group_image(image, actor: actor)
  end

  defp delete_pending(:huddl_cover_image, image_id, actor) do
    with {:ok, %{huddl_id: nil} = image} <- Communities.get_huddl_cover_image_by_id(image_id),
         do: Communities.soft_delete_huddl_cover_image(image, actor: actor)
  end

  defp storage(:group_image), do: storage(GroupImages)
  defp storage(:huddl_cover_image), do: storage(HuddlCoverImages)

  defp storage(module) do
    :huddlz
    |> Application.get_env(:image_storage_overrides, %{})
    |> Map.get(module, module)
  end
end
