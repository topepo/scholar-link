--[[
Scholar Link - A Quarto extension for bibliography enhancement

This filter does two things:
1. Links in-text citations (e.g., "(Wickham 2014)") to their corresponding
   reference entries in the bibliography
2. Adds Google Scholar search links to reference titles, making it easy
   for readers to find the full text or related works

IMPORTANT DESIGN DECISIONS:

Why we run citeproc ourselves:
  Quarto normally runs citeproc as part of its internal processing, but this
  happens AFTER user filters run. Since we need to modify the bibliography
  entries (which citeproc creates), we must run citeproc ourselves first.
  We then set suppress-bibliography=true to prevent Quarto from generating
  a duplicate bibliography.

Why we wrap Cite elements in Links before citeproc:
  Citeproc transforms Cite elements into formatted text (e.g., "(Author Year)").
  To make these citations clickable links to the bibliography, we wrap each
  Cite in a Link element BEFORE citeproc runs. Citeproc preserves the Link
  wrapper while formatting the citation text inside it.

Why we skip books:
  Books typically have their own websites, ISBN lookup pages, or publisher
  links. Adding a generic Google Scholar link is less useful. We identify
  books by their italicized titles (Emph elements) vs articles which have
  quoted titles (Span elements starting with curly quotes).

Why we skip entries with existing links:
  If a BibTeX entry already has a URL field or uses \href{} in the title,
  the author has provided a specific link. We respect that choice rather
  than overwriting it with a generic Scholar search.
]]

-- Unicode byte sequences for typographic curly quotes
-- Citeproc uses these when formatting titles in the bibliography
local LEFT_QUOTE = "\226\128\156"   -- " (U+201C)
local RIGHT_QUOTE = "\226\128\157"  -- " (U+201D)


--[[
Cleans a title string for use in a Google Scholar search query.

BibTeX titles often contain:
- Braces {} for capitalization preservation (e.g., "{Bayes}" to keep the B capital)
- LaTeX commands (e.g., \textit{}, \emph{})
- Typographic characters that citeproc adds (curly quotes, em dashes)

Google Scholar works better with clean ASCII text, so we normalize these.
]]
local function clean_title(str)
  if str then
    -- Remove BibTeX braces used for capitalization (e.g., {DNA} -> DNA)
    str = str:gsub("[{}]", "")

    -- Remove LaTeX commands (e.g., \textbf{word} -> word)
    str = str:gsub("\\[a-zA-Z]+", "")

    -- Normalize typographic characters to ASCII equivalents
    -- These are UTF-8 byte sequences for the Unicode characters
    str = str:gsub("\226\128\153", "'")  -- ' Right single quote (U+2019)
    str = str:gsub("\226\128\152", "'")  -- ' Left single quote (U+2018)
    str = str:gsub("\226\128\157", '"')  -- " Right double quote (U+201D)
    str = str:gsub("\226\128\156", '"')  -- " Left double quote (U+201C)
    str = str:gsub("\226\128\148", "-")  -- — Em dash (U+2014)
    str = str:gsub("\226\128\147", "-")  -- – En dash (U+2013)

    -- Collapse multiple spaces and trim
    str = str:gsub("%s+", " ")
    str = str:gsub("^%s+", ""):gsub("%s+$", "")
  end
  return str
end


--[[
URL-encodes a string for use in a query parameter.

Characters that are safe in URLs are preserved; others are percent-encoded.
Spaces become + (standard for query strings).
]]
local function url_encode(str)
  if str then
    -- Convert newlines to spaces first
    str = str:gsub("\n", " ")

    -- Percent-encode all characters except unreserved ones (RFC 3986)
    -- Unreserved: A-Z a-z 0-9 - _ . ~
    str = str:gsub("([^%w %-%_%.%~])", function(c)
      return string.format("%%%02X", string.byte(c))
    end)

    -- Spaces become + in query strings (application/x-www-form-urlencoded)
    str = str:gsub(" ", "+")
  end
  return str
end


--[[
Creates a Google Scholar search link for the given title.

The search uses exact phrase matching (quotes around the title) to find
the specific work rather than pages that happen to contain the words.
]]
local function create_scholar_link(content, title)
  local clean = clean_title(title)
  -- %22 is URL-encoded double quote for exact phrase search
  local url = "https://scholar.google.com/scholar?q=%22" .. url_encode(clean) .. "%22"
  return pandoc.Link(content, url)
end


--[[
Checks if a Span element contains a quoted title.

In CSL/citeproc output, article titles are wrapped in typographic curly
quotes: "Title Here". Book titles are italicized instead (Emph elements).
We use this to distinguish articles (which get Scholar links) from books
(which don't).
]]
local function starts_with_quote(span)
  if #span.content > 0 and span.content[1].t == "Str" then
    return span.content[1].text:match("^" .. LEFT_QUOTE)
  end
  return false
end


--[[
Recursively checks if an element contains any Link elements.

Used to detect entries that already have links (from BibTeX url field
or \href{} in the title). We don't want to add Scholar links to these
since the author has already provided a specific link.
]]
local function contains_link(elem)
  local found = false

  -- Check if this element itself is a Link
  if elem.t == "Link" then
    return true
  end

  -- Recursively check children using Pandoc's walk function
  if elem.walk then
    elem:walk({
      Link = function()
        found = true
      end
    })
  end

  return found
end


--[[
Processes a single bibliography entry (csl-entry div).

Returns the modified entry if a Scholar link was added, or nil if:
- The element isn't a csl-entry
- The entry already contains a link
- The entry is a book (italicized title) rather than an article (quoted title)
]]
local function process_entry(entry)
  -- Only process Div elements
  if entry.t ~= "Div" then return nil end

  -- Check for the csl-entry class that citeproc adds to bibliography entries
  local is_entry = false
  for _, c in ipairs(entry.classes) do
    if c == "csl-entry" then is_entry = true; break end
  end
  if not is_entry then return nil end

  -- Skip entries that already have links (url field, \href in title, etc.)
  -- This respects author-provided links rather than overwriting them
  if contains_link(entry) then
    return nil
  end

  local done = false

  -- Look for quoted titles (articles, conference papers, etc.)
  -- These appear as Span elements starting with a left curly quote
  entry = entry:walk({
    Span = function(span)
      if not done and starts_with_quote(span) then
        -- Extract the title text, removing the surrounding quotes and trailing period
        local title = pandoc.utils.stringify(span)
        title = title:gsub("^" .. LEFT_QUOTE, "")  -- Remove opening quote
        title = title:gsub(RIGHT_QUOTE .. "$", "") -- Remove closing quote
        title = title:gsub("%.$", "")              -- Remove trailing period

        done = true
        return create_scholar_link({span}, title)
      end
    end
  })

  -- NOTE: We intentionally do NOT process Emph elements (book titles).
  -- Books are identified by italicized titles in CSL output.
  -- They typically have dedicated pages, so generic Scholar links are less useful.

  return done and entry or nil
end


--[[
Main filter function - processes the entire Pandoc document.

This is a Pandoc filter entry point. It receives the full document AST
and returns a modified version.
]]
function Pandoc(doc)
  -- Enable citation linking (citeproc will create links from citations to refs)
  doc.meta["link-citations"] = true

  --[[
  STEP 1: Wrap citations in links BEFORE citeproc runs

  Citeproc transforms Cite elements like [@wickham2014] into formatted text
  like "(Wickham 2014)". After this transformation, we can't easily identify
  which text came from which citation.

  By wrapping each Cite in a Link to its reference (#ref-ID) BEFORE citeproc
  runs, the link survives the transformation. The result is clickable
  citations that jump to the bibliography entry.
  ]]
  doc = doc:walk({
    Cite = function(cite)
      -- Get the citation key (e.g., "wickham2014" from [@wickham2014])
      local first_id = cite.citations[1].id
      -- Wrap the Cite in a Link pointing to the reference entry
      return pandoc.Link({cite}, "#ref-" .. first_id)
    end
  })

  --[[
  STEP 2: Run citeproc to process citations and generate bibliography

  We run citeproc ourselves rather than letting Quarto do it because:
  1. Quarto's citeproc runs AFTER all user filters
  2. We need to modify the bibliography entries that citeproc creates
  3. By running it here, we can then process the results

  Requires Pandoc 2.19+ for pandoc.utils.citeproc()
  ]]
  if PANDOC_VERSION >= pandoc.types.Version("2.19") then
    doc = pandoc.utils.citeproc(doc)
  end

  --[[
  STEP 3: Add Google Scholar links to bibliography entries

  Find the refs div (created by citeproc) and process each entry.
  Only article titles (quoted) get Scholar links; books (italicized) don't.
  Entries with existing links are left unchanged.
  ]]
  for i, block in ipairs(doc.blocks) do
    if block.t == "Div" and block.identifier == "refs" then
      local new_content = {}
      for _, item in ipairs(block.content) do
        local processed = process_entry(item)
        -- Use processed entry if modified, otherwise keep original
        table.insert(new_content, processed or item)
      end
      block.content = new_content
      doc.blocks[i] = block
      break  -- Only one refs div exists
    end
  end

  --[[
  STEP 4: Prevent duplicate bibliography

  Since we ran citeproc ourselves, Quarto would generate a second bibliography
  if we don't stop it. Setting suppress-bibliography=true tells Quarto's
  rendering pipeline to skip its own citeproc/bibliography generation.
  ]]
  doc.meta["suppress-bibliography"] = true

  return doc
end
