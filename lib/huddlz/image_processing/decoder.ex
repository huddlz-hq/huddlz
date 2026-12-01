defmodule Huddlz.ImageProcessing.Decoder do
  @moduledoc """
  Runs libvips in a separate local VM. Stopping an Elixir task cannot preempt a
  running native decoder. The pool owns this VM and retires it on a timeout or
  when the caller disappears. Only paths and completion status cross stdio.
  """

  alias Huddlz.ImageProcessing

  defstruct [:peer, :original, :thumbnail]

  def start_link do
    executable =
      Path.join([
        to_string(:code.root_dir()),
        "erts-#{:erlang.system_info(:version)}",
        "bin",
        "erlexec"
      ])

    {:ok, peer, _node} =
      :peer.start_link(%{
        exec: to_charlist(executable),
        connection: :standard_io,
        shutdown: :close,
        args: ~w(+S 1:1 +SDcpu 1 +SDio 1 -noinput)c ++ boot_args() ++ [~c"-pa" | :code.get_path()]
      })

    :ok = :peer.call(peer, __MODULE__, :warm, [], 15_000)
    %__MODULE__{peer: peer, original: temp_file(peer), thumbnail: temp_file(peer)}
  end

  @doc false
  def warm do
    ImageProcessing.configure_libvips()
    sample = Image.new!(8, 8, color: :white) |> Image.write!(:memory, suffix: ".jpg")
    {:ok, _original, _thumbnail} = ImageProcessing.prepare(sample, "image/jpeg", :square)
    :ok
  end

  defp temp_file(owner) do
    path = Plug.Upload.random_file!("picture")
    :ok = Plug.Upload.give_away(path, owner)
    path
  end

  # Mix releases bundle their own clean boot script and ERTS.
  defp boot_args do
    case System.get_env("RELEASE_ROOT") do
      nil ->
        []

      root ->
        script = Path.join([root, "releases", System.fetch_env!("RELEASE_VSN"), "start_clean"])

        [
          ~c"-boot",
          to_charlist(script),
          ~c"-boot_var",
          ~c"RELEASE_LIB",
          to_charlist(Path.join(root, "lib"))
        ]
    end
  end

  def stop(%__MODULE__{peer: peer}) do
    monitor = Process.monitor(peer)
    :peer.cast(peer, :erlang, :halt, [0, [flush: false]])

    receive do
      {:DOWN, ^monitor, :process, ^peer, _reason} -> :ok
    after
      1_000 ->
        # Closing the controlling pipe independently halts a stdio peer.
        Process.demonitor(monitor, [:flush])
        :peer.stop(peer)
    end
  end

  def prepare(decoder, source, type, shape, limits) do
    paths = {decoder.original, decoder.thumbnail}
    timeout = Application.get_env(:huddlz, :picture_decode_timeout, 15_000)

    :peer.call(
      decoder.peer,
      __MODULE__,
      :write,
      [source, type, shape, limits, paths],
      timeout
    )
  catch
    :exit, {:timeout, _call} -> {:error, :decode_timeout}
    :exit, {:normal, _call} -> {:error, :decoder_stopped}
    :exit, {:noproc, _call} -> {:error, :decoder_stopped}
  end

  @doc false
  def write(source, type, shape, limits, {original_path, thumbnail_path}) do
    fits? = &(limits.validate_file_size(&1) == :ok)

    with {:ok, binary} <- File.read(source),
         {:ok, original, thumbnail} <- prepare_picture(binary, type, shape, fits?),
         :ok <- limits.validate_file_size(byte_size(original)),
         :ok <- File.write(original_path, original),
         :ok <- File.write(thumbnail_path, thumbnail) do
      {:ok, byte_size(original)}
    end
  end

  defp prepare_picture(binary, type, shape, fits?) do
    case ImageProcessing.prepare(binary, type, shape, fits?) do
      {:ok, _, _} = prepared -> prepared
      {:error, {reason, _}} = refusal when reason in [:side_too_long, :too_many_pixels] -> refusal
      {:error, reason} = refusal when reason in [:too_many_frames, :too_many_scans] -> refusal
      {:error, _} -> {:error, :invalid_image}
    end
  end
end
