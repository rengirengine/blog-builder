defmodule Build.Text do
  @moduledoc "Small text routines shared by the post pages and the feed."

  def esc(s) do
    s |> String.replace("&", "&amp;") |> String.replace("<", "&lt;") |> String.replace(">", "&gt;")
  end

  def esc_attr(s), do: s |> esc() |> String.replace("\"", "&quot;")

  @doc "The words in a bit of HTML, with entities like `&amp;` read as text."
  def plain(fragment), do: fragment |> String.replace(~r/<[^>]*>/, "") |> unescape_html()

  # HTML 4 names and the HTML5 names for ASCII. The number after each name is in hex.
  @codes ~w(
    Aacute c1 aacute e1 Acirc c2 acirc e2 acute b4 AElig c6 aelig e6 Agrave c0 agrave e0 alefsym
    2135 Alpha 391 alpha 3b1 AMP 26 amp 26 and 2227 ang 2220 apos 27 Aring c5 aring e5 ast 2a
    asymp 2248 Atilde c3 atilde e3 Auml c4 auml e4 bdquo 201e Beta 392 beta 3b2 brvbar a6 bsol
    5c bull 2022 cap 2229 Ccedil c7 ccedil e7 cedil b8 cent a2 Chi 3a7 chi 3c7 circ 2c6 clubs
    2663 colon 3a comma 2c commat 40 cong 2245 COPY a9 copy a9 crarr 21b5 cup 222a curren a4
    Dagger 2021 dagger 2020 dArr 21d3 darr 2193 deg b0 Delta 394 delta 3b4 DiacriticalGrave 60
    diams 2666 divide f7 dollar 24 Eacute c9 eacute e9 Ecirc ca ecirc ea Egrave c8 egrave e8
    empty 2205 emsp 2003 ensp 2002 Epsilon 395 epsilon 3b5 equals 3d equiv 2261 Eta 397 eta 3b7
    ETH d0 eth f0 Euml cb euml eb euro 20ac excl 21 exist 2203 fnof 192 forall 2200 frac12 bd
    frac14 bc frac34 be frasl 2044 Gamma 393 gamma 3b3 ge 2265 grave 60 GT 3e gt 3e hArr 21d4
    harr 2194 Hat 5e hearts 2665 hellip 2026 Iacute cd iacute ed Icirc ce icirc ee iexcl a1
    Igrave cc igrave ec image 2111 infin 221e int 222b Iota 399 iota 3b9 iquest bf isin 2208
    Iuml cf iuml ef Kappa 39a kappa 3ba Lambda 39b lambda 3bb lang 27e8 laquo ab lArr 21d0 larr
    2190 lbrace 7b lbrack 5b lceil 2308 lcub 7b ldquo 201c le 2264 lfloor 230a lowast 2217
    lowbar 5f loz 25ca lpar 28 lrm 200e lsaquo 2039 lsqb 5b lsquo 2018 LT 3c lt 3c macr af mdash
    2014 micro b5 midast 2a middot b7 minus 2212 Mu 39c mu 3bc nabla 2207 nbsp a0 ndash 2013 ne
    2260 NewLine a ni 220b not ac notin 2209 nsub 2284 Ntilde d1 ntilde f1 Nu 39d nu 3bd num 23
    Oacute d3 oacute f3 Ocirc d4 ocirc f4 OElig 152 oelig 153 Ograve d2 ograve f2 oline 203e
    Omega 3a9 omega 3c9 Omicron 39f omicron 3bf oplus 2295 or 2228 ordf aa ordm ba Oslash d8
    oslash f8 Otilde d5 otilde f5 otimes 2297 Ouml d6 ouml f6 para b6 part 2202 percnt 25 period
    2e permil 2030 perp 22a5 Phi 3a6 phi 3c6 Pi 3a0 pi 3c0 piv 3d6 plus 2b plusmn b1 pound a3
    Prime 2033 prime 2032 prod 220f prop 221d Psi 3a8 psi 3c8 quest 3f QUOT 22 quot 22 radic
    221a rang 27e9 raquo bb rArr 21d2 rarr 2192 rbrace 7d rbrack 5d rceil 2309 rcub 7d rdquo
    201d real 211c REG ae reg ae rfloor 230b Rho 3a1 rho 3c1 rlm 200f rpar 29 rsaquo 203a rsqb
    5d rsquo 2019 sbquo 201a Scaron 160 scaron 161 sdot 22c5 sect a7 semi 3b shy ad Sigma 3a3
    sigma 3c3 sigmaf 3c2 sim 223c sol 2f spades 2660 sub 2282 sube 2286 sum 2211 sup 2283 sup1
    b9 sup2 b2 sup3 b3 supe 2287 szlig df Tab 9 Tau 3a4 tau 3c4 there4 2234 Theta 398 theta 3b8
    thetasym 3d1 thinsp 2009 THORN de thorn fe tilde 2dc times d7 trade 2122 Uacute da uacute fa
    uArr 21d1 uarr 2191 Ucirc db ucirc fb Ugrave d9 ugrave f9 uml a8 UnderBar 5f upsih 3d2
    Upsilon 3a5 upsilon 3c5 Uuml dc uuml fc verbar 7c vert 7c VerticalLine 7c weierp 2118 Xi 39e
    xi 3be Yacute dd yacute fd yen a5 Yuml 178 yuml ff Zeta 396 zeta 3b6 zwj 200d zwnj 200c
  )
  @named @codes
         |> Enum.chunk_every(2)
         |> Map.new(fn [name, hex] -> {name, <<String.to_integer(hex, 16)::utf8>>} end)

  # These old names also turn up without a semicolon.
  @legacy ~w(
    AElig AMP Aacute Acirc Agrave Aring Atilde Auml COPY Ccedil ETH Eacute Ecirc Egrave Euml GT
    Iacute Icirc Igrave Iuml LT Ntilde Oacute Ocirc Ograve Oslash Otilde Ouml QUOT REG THORN
    Uacute Ucirc Ugrave Uuml Yacute aacute acirc acute aelig agrave amp aring atilde auml brvbar
    ccedil cedil cent copy curren deg divide eacute ecirc egrave eth euml frac12 frac14 frac34
    gt iacute icirc iexcl igrave iquest iuml laquo lt macr micro middot nbsp not ntilde oacute
    ocirc ograve ordf ordm oslash otilde ouml para plusmn pound quot raquo reg sect shy sup1
    sup2 sup3 szlig thorn times uacute ucirc ugrave uml uuml yacute yen yuml
  )

  @entities @named
            |> Map.new(fn {name, char} -> {name <> ";", char} end)
            |> Map.merge(Map.take(@named, @legacy))

  # In HTML, &#128; is a euro sign. A few other old character codes work the same way.
  @cp1252 %{
    0x00 => "\u{FFFD}", 0x0D => "\r", 0x80 => "\u{20AC}", 0x81 => "\u{81}", 0x82 => "\u{201A}",
    0x83 => "\u{192}", 0x84 => "\u{201E}", 0x85 => "\u{2026}", 0x86 => "\u{2020}",
    0x87 => "\u{2021}", 0x88 => "\u{2C6}", 0x89 => "\u{2030}", 0x8A => "\u{160}",
    0x8B => "\u{2039}", 0x8C => "\u{152}", 0x8D => "\u{8D}", 0x8E => "\u{17D}", 0x8F => "\u{8F}",
    0x90 => "\u{90}", 0x91 => "\u{2018}", 0x92 => "\u{2019}", 0x93 => "\u{201C}",
    0x94 => "\u{201D}", 0x95 => "\u{2022}", 0x96 => "\u{2013}", 0x97 => "\u{2014}",
    0x98 => "\u{2DC}", 0x99 => "\u{2122}", 0x9A => "\u{161}", 0x9B => "\u{203A}",
    0x9C => "\u{153}", 0x9D => "\u{9D}", 0x9E => "\u{17E}", 0x9F => "\u{178}"
  }

  @doc "Reads HTML references such as `&copy;` and `&#169;`."
  def unescape_html(s) do
    if String.contains?(s, "&") do
      Regex.replace(~r/&(#[0-9]+;?|#[xX][0-9a-fA-F]+;?|[^\t\n\f <&#;]{1,32};?)/u, s, fn _, ref ->
        reference(ref)
      end)
    else
      s
    end
  end

  defp reference("#" <> number) do
    code =
      case number do
        <<x, hex::binary>> when x in ~c"xX" -> String.to_integer(String.trim_trailing(hex, ";"), 16)
        decimal -> String.to_integer(String.trim_trailing(decimal, ";"))
      end

    cond do
      Map.has_key?(@cp1252, code) -> @cp1252[code]
      code in 0xD800..0xDFFF or code > 0x10FFFF -> "\u{FFFD}"
      not_a_character?(code) -> ""
      true -> <<code::utf8>>
    end
  end

  defp reference(name) do
    case Map.fetch(@entities, name) do
      {:ok, char} -> char
      :error -> longest_prefix(name, byte_size(name) - 1)
    end
  end

  defp not_a_character?(code) do
    code in 0x01..0x08 or code == 0x0B or code in 0x0E..0x1F or code in 0x7F..0x9F or
      code in 0xFDD0..0xFDEF or Bitwise.band(code, 0xFFFE) == 0xFFFE
  end

  # &copy2026 still reads as ©2026.
  defp longest_prefix(name, size) when size >= 2 do
    case Map.fetch(@entities, binary_part(name, 0, size)) do
      {:ok, char} -> char <> binary_part(name, size, byte_size(name) - size)
      :error -> longest_prefix(name, size - 1)
    end
  end

  defp longest_prefix(name, _size), do: "&" <> name

  @doc "Quotes a URL for use in a link. By default the slashes stay."
  def url_encode(s, safe \\ "/") do
    safe = String.to_charlist(safe)
    URI.encode(s, &(URI.char_unreserved?(&1) or &1 in safe))
  end

  @doc "Reads percent escapes. A stray percent sign is fine."
  def url_decode(s) do
    Regex.replace(~r/(?:%[0-9A-Fa-f]{2})+/, s, fn escapes ->
      escapes |> URI.decode() |> String.replace_invalid()
    end)
  end

  def casefold(s), do: s |> :string.casefold() |> IO.chardata_to_string()

  def words(s), do: String.split(s, ~r/\s+/u, trim: true)

  @doc "One space between words, none at either end."
  def squeeze(s), do: s |> words() |> Enum.join(" ")

  def label_key(s), do: s |> squeeze() |> casefold()

  @doc "Puts `post 9` before `post 10`."
  def natural(s) do
    ~r/[0-9]+/
    |> Regex.split(s, include_captures: true)
    |> Enum.map(fn part ->
      if Regex.match?(~r/\A[0-9]+\z/, part), do: String.to_integer(part), else: casefold(part)
    end)
  end

  @doc "Folds `.` and `..` into a relative path and cleans up extra slashes."
  def normpath(path) do
    path
    |> String.split("/")
    |> Enum.reduce([], fn
      part, parts when part in ["", "."] -> parts
      "..", [part | parts] when part != ".." -> parts
      part, parts -> [part | parts]
    end)
    |> case do
      [] -> "."
      parts -> parts |> Enum.reverse() |> Enum.join("/")
    end
  end

  @doc "Splits at the first separator. A missing separator leaves the right half empty."
  def partition(s, sep) do
    case String.split(s, sep, parts: 2) do
      [head, tail] -> {head, tail}
      [head] -> {head, ""}
    end
  end

  @doc "Splits at the last separator. With no separator, the whole string goes on the right."
  def rpartition(s, sep) do
    case :binary.matches(s, sep) do
      [] ->
        {"", s}

      matches ->
        {at, size} = List.last(matches)
        {binary_part(s, 0, at), binary_part(s, at + size, byte_size(s) - at - size)}
    end
  end

  def drop_md_extension(name), do: Regex.replace(~r/\.(?:md|markdown)$/i, name, "")

  # Keep the same idea of a space as Python's str.isspace().
  @spaces [?\t, ?\n, ?\v, ?\f, ?\r, 0x1C, 0x1D, 0x1E, 0x1F, ?\s, 0x85, 0xA0, 0x1680] ++
            Enum.to_list(0x2000..0x200A) ++ [0x2028, 0x2029, 0x202F, 0x205F, 0x3000]

  def space?(char), do: char in @spaces

  @months ~w(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec)

  def nice_date(date) do
    day = date.day |> Integer.to_string() |> String.pad_leading(2, "0")
    "#{day} #{Enum.at(@months, date.month - 1)} #{date.year}"
  end

  def time_tag(date), do: ~s(<time datetime="#{Date.to_iso8601(date)}">#{nice_date(date)}</time>)
end
