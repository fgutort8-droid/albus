// _shared/text.ts — text from outside, made safe to store and to show.

/**
 * What the database refuses, and what makes a line read as something it is not.
 *
 * A NUL is refused by Postgres, and so is half an emoji, which is also what
 * cutting a string at a fixed length can leave behind. Left in, either is only
 * found out when the result is saved, after the AI has been paid for. The
 * characters that reverse the direction of text go as well: in a title they
 * can make one thing read as another. Tabs and new lines stay.
 */
const UNWANTED = /[^\P{Cc}\t\n\r]|[\u202A-\u202E\u2066-\u2069]/gu;

/**
 * Page breaks and the rarer ways to start a line, which an exported file can
 * use. Taken out like the rest, the last word of one page would run into the
 * first of the next.
 */
const LINE_BREAKS = /[\v\f\u0085]/g;

/** At most `max` characters of `raw`, without the above. For the student's text and the AI's. */
export function cleanText(raw: string, max = Number.MAX_SAFE_INTEGER): string {
  return raw
    .replace(LINE_BREAKS, "\n")
    .replace(UNWANTED, "")
    .slice(0, max)
    .replace(/[\uD800-\uDBFF]$/, "")
    .toWellFormed();
}

/**
 * The most tokens `text` can be: one for each byte, once it is spelled out
 * (NFKC). English is really about a quarter of this.
 */
function mostTokens(text: string): number {
  return new TextEncoder().encode(text.normalize("NFKC")).length;
}

/**
 * The start of `text`, as much of it as is sure to fit in `max` tokens: a call
 * is paid for by the token, and what it may cost is set aside before it runs.
 */
export function clipToTokens(text: string, max: number): string {
  if (mostTokens(text) <= max) return text;
  const characters = [...text];
  let fits = 0;
  let tooMany = characters.length;
  while (tooMany - fits > 1) {
    const middle = (fits + tooMany) >> 1;
    if (mostTokens(characters.slice(0, middle).join("")) <= max) fits = middle;
    else tooMany = middle;
  }
  return characters.slice(0, fits).join("");
}
