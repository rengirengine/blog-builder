defmodule Build.Image do
  @moduledoc "Reads the size of a local PNG, GIF, JPEG, WebP or SVG."
  import Bitwise

  @units %{
    "" => 1,
    "px" => 1,
    "pt" => 4 / 3,
    "pc" => 16,
    "mm" => 96 / 25.4,
    "cm" => 96 / 2.54,
    "in" => 96
  }

  def size(path) do
    case File.read(path) do
      {:ok, data} -> size(data, path)
      {:error, _reason} -> nil
    end
  end

  defp size(<<0x89, "PNG\r\n", 0x1A, "\n", _length::32, "IHDR", w::32, h::32, _::binary>>, _path),
    do: {w, h}

  defp size(<<"GIF8", v, "a", w::little-16, h::little-16, _::binary>>, _path) when v in ~c"79",
    do: {w, h}

  defp size(<<"RIFF", _size::32, "WEBP", chunk::binary>>, _path), do: webp(chunk)
  defp size(<<0xFF, 0xD8, rest::binary>>, _path), do: jpeg(rest, false)

  defp size(data, path) do
    if path |> String.downcase() |> String.ends_with?([".svg", ".svgz"]),
      do: svg(binary_part(data, 0, min(byte_size(data), 65536)))
  end

  defp webp(<<"VP8 ", _::binary-size(7), 0x9D, 0x01, 0x2A, w::little-16, h::little-16, _::binary>>),
    do: {band(w, 0x3FFF), band(h, 0x3FFF)}

  defp webp(<<"VP8L", _::binary-size(4), 0x2F, bits::little-32, _::binary>>),
    do: {band(bits, 0x3FFF) + 1, band(bsr(bits, 14), 0x3FFF) + 1}

  defp webp(<<"VP8X", _::binary-size(8), w::little-24, h::little-24, _::binary>>),
    do: {w + 1, h + 1}

  defp webp(_chunk), do: nil

  # Phones sometimes save portraits sideways. Check Exif before using the width and height.
  defp jpeg(data, turned) do
    case marker(data) do
      {m, rest} when m == 0x01 or m in 0xD0..0xD8 -> jpeg(rest, turned)
      {m, <<size::16, rest::binary>>} when size >= 2 -> segment(m, size - 2, rest, turned)
      _ -> nil
    end
  end

  defp marker(<<0xFF, rest::binary>>), do: fill(rest)
  defp marker(<<_, rest::binary>>), do: marker(rest)
  defp marker(<<>>), do: nil

  defp fill(<<0xFF, rest::binary>>), do: fill(rest)
  defp fill(<<m, _::binary>>) when m in [0xD9, 0xDA], do: nil
  defp fill(<<m, rest::binary>>), do: {m, rest}
  defp fill(<<>>), do: nil

  defp segment(0xE1, size, rest, turned) do
    {body, rest} = take(rest, size)
    jpeg(rest, exif_orientation(body) in [5, 6, 7, 8] or turned)
  end

  defp segment(m, _size, rest, turned) when m in 0xC0..0xCF and m not in [0xC4, 0xC8, 0xCC] do
    case rest do
      <<_precision, h::16, w::16, _::binary>> -> if turned, do: {h, w}, else: {w, h}
      _ -> nil
    end
  end

  defp segment(_m, size, rest, turned), do: rest |> take(size) |> elem(1) |> jpeg(turned)

  defp take(data, size) when byte_size(data) >= size, do: :erlang.split_binary(data, size)
  defp take(data, _size), do: {data, <<>>}

  defp exif_orientation(<<"Exif", 0, 0, tiff::binary>>) do
    order =
      case tiff do
        <<"II", _::binary>> -> :little
        <<"MM", _::binary>> -> :big
        _ -> nil
      end

    with true <- order != nil,
         at when at != nil <- uint(tiff, 4, 4, order),
         count when count != nil <- uint(tiff, at, 2, order) do
      orientation(tiff, at, count, 0, order)
    else
      _ -> nil
    end
  end

  defp exif_orientation(_body), do: nil

  defp orientation(_tiff, _at, count, k, _order) when k >= count, do: nil

  defp orientation(tiff, at, count, k, order) do
    entry = at + 2 + 12 * k

    case uint(tiff, entry, 2, order) do
      0x0112 -> uint(tiff, entry + 8, 2, order)
      nil -> nil
      _tag -> orientation(tiff, at, count, k + 1, order)
    end
  end

  defp uint(data, at, size, order) when at >= 0 and at + size <= byte_size(data),
    do: :binary.decode_unsigned(binary_part(data, at, size), order)

  defp uint(_data, _at, _size, _order), do: nil

  defp svg(data) do
    with [tag] <- Regex.run(~r/<svg\b[^>]*>/i, data),
         tag = String.replace_invalid(tag),
         {:ok, w} <- svg_length(tag, "width"),
         {:ok, h} <- svg_length(tag, "height"),
         true <- w != 0 and h != 0 do
      {w, h}
    else
      _ -> nil
    end
  end

  defp svg_length(tag, name) do
    with [_, value] <- Regex.run(~r/(?<![\w:-])#{name}\s*=\s*["']([^"']*)["']/u, tag),
         [_, number | unit] <- Regex.run(~r/^\s*([0-9]*\.?[0-9]+)\s*(px|pt|pc|mm|cm|in)?\s*$/u, value) do
      {:ok, round_even(to_float(number) * @units[Enum.at(unit, 0, "")])}
    else
      _ -> :error
    end
  end

  defp to_float("." <> _ = number), do: to_float("0" <> number)

  defp to_float(number) do
    {value, _rest} = Float.parse(number)
    value
  end

  defp round_even(x) do
    n = round(x)
    if abs(x - trunc(x)) == 0.5 and rem(n, 2) != 0, do: n - sign(x), else: n
  end

  defp sign(x) when x < 0, do: -1
  defp sign(_x), do: 1
end
