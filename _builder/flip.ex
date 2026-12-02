defmodule Build.Flip do
  @moduledoc """
  Each page has a .flip.html copy for the other light setting.
  The switch opens that copy. Its links keep the lights as you left them.
  """
  import Build.Text

  @suffix ".flip.html"

  def name(name), do: String.replace_suffix(name, ".html", "") <> @suffix

  @doc "Returns a {path, html} pair for each copy."
  def pair(rel, html, pages) do
    [{rel, switch(html, name(Path.basename(rel)))}, {name(rel), twin(html, rel, pages)}]
  end

  @doc "Points the switch at the other copy in the same folder."
  def switch(html, target) do
    href = ~s( href="#{esc_attr(url_encode(target))}#lights")

    Regex.replace(
      ~r/<a\b[^>]*\bid="lights"[^>]*>/,
      html,
      fn tag -> Regex.replace(~r/\shref="[^"]*"/, tag, fn _ -> href end, global: false) end,
      global: false
    )
  end

  defp twin(html, rel, pages) do
    here = Path.dirname(rel)

    html =
      Regex.replace(~r/(\shref=")([^"]*)(")/, html, fn _, open, url, close ->
        open <> flip_url(url, here, pages) <> close
      end)

    html = switch(html, Path.basename(rel))
    html = Regex.replace(~r/<html\b[^>]*>/, html, &mark/1, global: false)
    # Let search engines list the post only once.
    String.replace(html, "</head>", ~s(<meta name="robots" content="noindex">\n</head>), global: false)
  end

  defp flip_url(url, here, pages) do
    [path | _] = String.split(url, ["?", "#"], parts: 2)
    rest = binary_part(url, byte_size(path), byte_size(url) - byte_size(path))

    if String.ends_with?(path, ".html") and
         not Regex.match?(~r/^(?:[A-Za-z][A-Za-z0-9+.-]*:|\/)/, url) and
         MapSet.member?(pages, normpath(here <> "/" <> url_decode(path))),
       do: name(path) <> rest,
       else: url
  end

  defp mark(tag) do
    if Regex.match?(~r/\sclass="/, tag),
      do: Regex.replace(~r/(\sclass=")/, tag, "\\1flip ", global: false),
      else: String.replace_suffix(tag, ">", ~s( class="flip">))
  end
end
