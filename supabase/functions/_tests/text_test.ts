import { assertEquals } from "jsr:@std/assert@1";
import { errorResponse, HttpError, jsonResponse } from "../_shared/http.ts";
import { cleanText, clipToTokens } from "../_shared/text.ts";

Deno.test("ordinary text is left exactly as it was", () => {
  for (
    const text of [
      "Photosynthesis: 6CO\u2082 + 6H\u2082O \u2192 C\u2086H\u2081\u2082O\u2086",
      "Espa\u00F1ol, \u65E5\u672C\u8A9E, \u0639\u0631\u0628\u064A, \u05E2\u05D1\u05E8\u05D9\u05EA",
      "One\n\tTwo\r\nThree \u{1F468}\u200D\u{1F469}\u200D\u{1F467} <b>bold</b> **stars**",
    ]
  ) {
    assertEquals(cleanText(text), text);
  }
});

Deno.test("what the database refuses, and what reverses a line, is taken out", () => {
  assertEquals(cleanText("a\u0000b\u0007c\u009Fd"), "abcd");
  assertEquals(cleanText("invoice\u202Efdp.exe\u2069"), "invoicefdp.exe");
  assertEquals(cleanText("\uD83D start, \uDE00 middle"), "\uFFFD start, \uFFFD middle");
});

Deno.test("a page break is a new line, not a gap that closes up", () => {
  assertEquals(cleanText("the end.\fThe start"), "the end.\nThe start");
  assertEquals(cleanText("one\u000Btwo\u0085three"), "one\ntwo\nthree");
});

Deno.test("a limit never leaves half an emoji behind", () => {
  assertEquals(cleanText("ab\u{1F600}", 3), "ab");
  assertEquals(cleanText("ab\u{1F600}", 4), "ab\u{1F600}");
  assertEquals(cleanText("abcdef", 3), "abc");
});

Deno.test("text is cut to what is sure to fit in a number of tokens", () => {
  assertEquals(clipToTokens("abcdef", 6), "abcdef");
  assertEquals(clipToTokens("abcdef", 4), "abcd");
  assertEquals(clipToTokens("abcdef", 0), "");
  // Three bytes each, and never part of one.
  assertEquals(clipToTokens("\u8A55\u8A55\u8A55", 8), "\u8A55\u8A55");
  assertEquals(clipToTokens("ab\u{1F600}cd", 5), "ab");
  // One character that is spelled with eighteen, thirty-three bytes of them.
  assertEquals(clipToTokens("\uFDFA\uFDFA", 65), "\uFDFA");
  assertEquals(clipToTokens("\uFDFA\uFDFA", 66), "\uFDFA\uFDFA");
});

Deno.test("every answer names the deployed version it comes from, and only its number", () => {
  const before = Deno.env.get("DENO_DEPLOYMENT_ID");
  const named = () => jsonResponse({}).headers.get("x-function-version");
  try {
    Deno.env.delete("DENO_DEPLOYMENT_ID"); // as on a local server
    assertEquals(named(), null);
    Deno.env.set("DENO_DEPLOYMENT_ID", "project_1b2c3d4e-5f60-4711-8a9b-0c1d2e3f4a5b_13");
    assertEquals(named(), "13");
    assertEquals(errorResponse(new HttpError(405, "X")).headers.get("x-function-version"), "13");
    // Another shape than the documented one is not guessed at.
    Deno.env.set("DENO_DEPLOYMENT_ID", "1b2c3d4e-5f60-4711-8a9b-0c1d2e3f4a5b");
    assertEquals(named(), null);
  } finally {
    if (before === undefined) Deno.env.delete("DENO_DEPLOYMENT_ID");
    else Deno.env.set("DENO_DEPLOYMENT_ID", before);
  }
});

Deno.test("no answer may be kept in a cache, and none names a setting of ours", async () => {
  const ok = jsonResponse({ ok: true });
  assertEquals(ok.headers.get("cache-control"), "no-store");
  assertEquals(ok.headers.get("x-content-type-options"), "nosniff");

  const original = console.error;
  const logs: string[] = [];
  console.error = (...args) => logs.push(args.map(String).join(" "));
  try {
    const bad = errorResponse(new HttpError(500, "MISCONFIGURED", "SOME_SECRET_NAME is not set"));
    assertEquals(bad.status, 500);
    assertEquals(await bad.json(), { error: "INTERNAL_ERROR" });
    assertEquals(bad.headers.get("cache-control"), "no-store");
    assertEquals(logs, ["misconfigured: SOME_SECRET_NAME is not set"]);
  } finally {
    console.error = original;
  }
});
