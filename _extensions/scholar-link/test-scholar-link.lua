-- Unit tests for scholar-link filter
-- Run with: pandoc lua test-scholar-link.lua

local passed = 0
local failed = 0

local function test(name, condition)
  if condition then
    passed = passed + 1
    print("✓ " .. name)
  else
    failed = failed + 1
    print("✗ " .. name)
  end
end

local function test_eq(name, expected, actual)
  if expected == actual then
    passed = passed + 1
    print("✓ " .. name)
  else
    failed = failed + 1
    print("✗ " .. name)
    print("  expected: " .. tostring(expected))
    print("  actual:   " .. tostring(actual))
  end
end

-- Load the filter functions
local LEFT_QUOTE = "\226\128\156"
local RIGHT_QUOTE = "\226\128\157"

local function clean_title(str)
  if str then
    str = str:gsub("[{}]", "")
    str = str:gsub("\\[a-zA-Z]+", "")
    str = str:gsub("\226\128\153", "'")  -- Right single quote
    str = str:gsub("\226\128\152", "'")  -- Left single quote
    str = str:gsub("\226\128\157", '"')  -- Right double quote
    str = str:gsub("\226\128\156", '"')  -- Left double quote
    str = str:gsub("\226\128\148", "-")  -- Em dash
    str = str:gsub("\226\128\147", "-")  -- En dash
    str = str:gsub("%s+", " ")
    str = str:gsub("^%s+", ""):gsub("%s+$", "")
  end
  return str
end

local function url_encode(str)
  if str then
    str = str:gsub("\n", " ")
    str = str:gsub("([^%w %-%_%.%~])", function(c)
      return string.format("%%%02X", string.byte(c))
    end)
    str = str:gsub(" ", "+")
  end
  return str
end

local function starts_with_quote(span)
  if span.content and #span.content > 0 then
    local first = span.content[1]
    if first.t == "Str" then
      return first.text:match("^" .. LEFT_QUOTE) ~= nil
    end
  end
  return false
end

-- ============================================
-- Tests for clean_title
-- ============================================
print("\n=== clean_title tests ===")

test_eq("removes braces",
  "Hello World",
  clean_title("Hello {World}"))

test_eq("removes multiple braces",
  "Bayes not so stupid",
  clean_title("{Bayes} not so {stupid}"))

test_eq("removes LaTeX commands",
  "Hello World",
  clean_title("Hello \\textbf World"))

test_eq("normalizes curly apostrophe to straight",
  "it's working",
  clean_title("it\226\128\153s working"))

test_eq("normalizes em dash to hyphen",
  "one-two",
  clean_title("one\226\128\148two"))

test_eq("normalizes en dash to hyphen",
  "one-two",
  clean_title("one\226\128\147two"))

test_eq("trims whitespace",
  "hello",
  clean_title("  hello  "))

test_eq("normalizes multiple spaces",
  "hello world",
  clean_title("hello    world"))

test_eq("handles nil",
  nil,
  clean_title(nil))

test_eq("handles empty string",
  "",
  clean_title(""))

-- ============================================
-- Tests for url_encode
-- ============================================
print("\n=== url_encode tests ===")

test_eq("encodes spaces as plus",
  "hello+world",
  url_encode("hello world"))

test_eq("encodes special characters",
  "hello%3Fworld",
  url_encode("hello?world"))

test_eq("preserves alphanumeric",
  "HelloWorld123",
  url_encode("HelloWorld123"))

test_eq("encodes apostrophe",
  "it%27s",
  url_encode("it's"))

test_eq("preserves hyphens",
  "hello-world",
  url_encode("hello-world"))

test_eq("preserves underscores",
  "hello_world",
  url_encode("hello_world"))

test_eq("preserves periods",
  "hello.world",
  url_encode("hello.world"))

test_eq("preserves tildes",
  "hello~world",
  url_encode("hello~world"))

test_eq("converts newlines to spaces then plus",
  "hello+world",
  url_encode("hello\nworld"))

-- ============================================
-- Tests for starts_with_quote
-- ============================================
print("\n=== starts_with_quote tests ===")

-- Mock Span with quoted content
local quoted_span = {
  content = {
    {t = "Str", text = LEFT_QUOTE .. "Hello"}
  }
}
test("detects left curly quote", starts_with_quote(quoted_span))

-- Mock Span without quote
local unquoted_span = {
  content = {
    {t = "Str", text = "Hello"}
  }
}
test("rejects unquoted text", not starts_with_quote(unquoted_span))

-- Mock empty Span
local empty_span = {content = {}}
test("handles empty span", not starts_with_quote(empty_span))

-- Mock Span with non-Str first element
local non_str_span = {
  content = {
    {t = "Space"}
  }
}
test("handles non-Str first element", not starts_with_quote(non_str_span))

-- ============================================
-- Integration test: full query construction
-- ============================================
print("\n=== integration tests ===")

local function make_scholar_url(title)
  local clean = clean_title(title)
  return "https://scholar.google.com/scholar?q=%22" .. url_encode(clean) .. "%22"
end

test_eq("simple title URL",
  "https://scholar.google.com/scholar?q=%22Tidy+Data%22",
  make_scholar_url("Tidy Data"))

test_eq("title with braces URL",
  "https://scholar.google.com/scholar?q=%22Bayes+Theorem%22",
  make_scholar_url("{Bayes} Theorem"))

test_eq("title with special chars URL",
  "https://scholar.google.com/scholar?q=%22It%27s+Working+-+Really%3F%22",
  make_scholar_url("It\226\128\153s Working \226\128\148 Really?"))

-- ============================================
-- Summary
-- ============================================
print("\n=== Summary ===")
print(string.format("Passed: %d", passed))
print(string.format("Failed: %d", failed))
print(string.format("Total:  %d", passed + failed))

if failed > 0 then
  os.exit(1)
end
