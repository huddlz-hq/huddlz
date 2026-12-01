defmodule Huddlz.ImageProcessing.JPEG do
  @moduledoc false

  # libjpeg's usual three-component progression has ten scans. Allow custom
  # progressions while bounding passes over the coefficient buffer.
  @max_scans 32

  def check_scans(<<0xFF, 0xD8, rest::binary>>), do: next_marker(rest, 0)

  defp next_marker(<<0xFF, rest::binary>>, scans), do: marker(rest, scans)
  defp next_marker(_, _), do: {:error, :incomplete}

  defp marker(<<0xFF, rest::binary>>, scans), do: marker(rest, scans)
  defp marker(<<0xD9, _trailing::binary>>, _scans), do: :ok
  defp marker(<<0xDA, _::binary>>, @max_scans), do: {:error, :too_many_scans}
  defp marker(<<0x01, rest::binary>>, scans), do: next_marker(rest, scans)

  defp marker(<<code, length::16, rest::binary>>, scans)
       when code in 0xC0..0xFE and code not in 0xD0..0xD8 and length >= 2 and
              byte_size(rest) >= length - 2 do
    <<_header::binary-size(^length - 2), tail::binary>> = rest
    if code == 0xDA, do: entropy(tail, scans + 1), else: next_marker(tail, scans)
  end

  defp marker(_, _), do: {:error, :incomplete}

  defp entropy(data, scans) do
    case :binary.match(data, <<0xFF>>) do
      {offset, 1} ->
        <<_pixels::binary-size(^offset), 0xFF, rest::binary>> = data
        entropy_marker(rest, scans)

      :nomatch ->
        {:error, :incomplete}
    end
  end

  defp entropy_marker(<<0xFF, rest::binary>>, scans), do: entropy_marker(rest, scans)

  defp entropy_marker(<<code, rest::binary>>, scans) when code == 0 or code in 0xD0..0xD7,
    do: entropy(rest, scans)

  defp entropy_marker(rest, scans), do: marker(rest, scans)
end
