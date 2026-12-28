// _shared/anthropic.ts — the only place that talks to Claude.

import Anthropic from "npm:@anthropic-ai/sdk@0.120.0";
import { BREAKDOWN_JSON_SCHEMA } from "./breakdown_schema.ts";
import { GRADE_JSON_SCHEMA } from "./grade_prompt.ts";
import { HttpError } from "./http.ts";

/**
 * How long one request may take, from the start to the last byte of the answer.
 *
 * Just under the 150 seconds an Edge Function has to answer in. Past that the
 * function is stopped where it stands, before it can say what happened or hand
 * the student's marking back.
 */
export const ANSWER_WITHIN_MS = 140_000;

let client: Anthropic | null = null;

function getClient(): Anthropic {
  if (client) return client;
  const apiKey = Deno.env.get("ANTHROPIC_API_KEY");
  if (!apiKey) throw new HttpError(500, "MISCONFIGURED", "ANTHROPIC_API_KEY is not set");
  // One ledger reservation must map to at most one provider request. The
  // Messages API does not currently expose a dependable idempotency guarantee
  // for SDK retries, so a timeout after Anthropic accepted the request could
  // otherwise turn one reserved grading into several billed generations. A
  // student may retry from the app, but that new attempt must pass every rate,
  // entitlement, risk and monetary gate again.
  client = new Anthropic({ apiKey, maxRetries: 0, timeout: ANSWER_WITHIN_MS });
  return client;
}

export interface GenerationUsage {
  inputTokens: number;
  outputTokens: number;
  cacheWriteTokens: number;
  cacheReadTokens: number;
}

export interface GenerationResult extends GenerationUsage {
  raw: unknown;
  model: string;
}

class ProviderResponseError extends HttpError {
  constructor(error: HttpError, readonly usage: GenerationUsage | null) {
    super(error.status, error.code, error.message);
  }
}

/** Only validated billing counters cross this boundary, never response content. */
export function providerUsage(error: unknown): GenerationUsage | null {
  return error instanceof ProviderResponseError ? error.usage : null;
}

function readUsage(value: Anthropic.Usage): GenerationUsage | null {
  if (!value) return null;
  const counters = [
    value.input_tokens,
    value.output_tokens,
    value.cache_creation_input_tokens ?? 0,
    value.cache_read_input_tokens ?? 0,
  ];
  if (!counters.every((n) => Number.isSafeInteger(n) && n >= 0 && n <= 2147483647)) {
    return null;
  }
  return {
    inputTokens: counters[0],
    outputTokens: counters[1],
    cacheWriteTokens: counters[2],
    cacheReadTokens: counters[3],
  };
}

const NOTHING_USED: GenerationUsage = {
  inputTokens: 0,
  outputTokens: 0,
  cacheWriteTokens: 0,
  cacheReadTokens: 0,
};

/**
 * What to say, and what to record, when the provider did not answer with a
 * message.
 *
 * A 4xx (429 included) or an overload is the request being turned away before
 * a model ran, so nothing was used, and the ledger says so. After any other
 * 5xx, a timeout or a dropped connection the model may have run, so its cost
 * stays unknown and the reservation stands.
 */
function providerFailure(
  { status, type }: { status: number | undefined; type: string | null },
  unavailable: string,
  rejected: string,
): ProviderResponseError {
  const turnedAway = status !== undefined && type !== "timeout_error" &&
    ((status >= 400 && status < 500) || status === 529 || type === "overloaded_error");
  const usage = turnedAway ? NOTHING_USED : null;

  // Genuinely transient: the app falls back to its local planner, or says to
  // try again later.
  if (status === undefined || status === 429 || status >= 500) {
    console.error("anthropic transient error", status ?? "no answer");
    return new ProviderResponseError(
      new HttpError(503, "UPSTREAM_UNAVAILABLE", unavailable),
      usage,
    );
  }

  // Anything else will not fix itself: we sent something invalid, the key no
  // longer works, or the account is out of credit or at its spending limit.
  // Log it loudly; a quiet "try again later" would hide it.
  console.error("ANTHROPIC REQUEST REJECTED (our request, our key or our billing):", status);
  return new ProviderResponseError(new HttpError(502, "UPSTREAM_REJECTED", rejected), usage);
}

/** What to say when there is no answer: one that may come later, and one that won't. */
const NO_ANSWER = {
  plan: ["Plan generation is unavailable.", "Plan generation failed."],
  marking: ["Marking is unavailable right now.", "Albus could not mark this work."],
} as const;

/** One request to Claude, and its whole answer or the reason there is none. */
async function ask(
  what: keyof typeof NO_ANSWER,
  request: Anthropic.MessageCreateParamsNonStreaming,
): Promise<Anthropic.Message> {
  const anthropic = getClient();
  try {
    // The library's own timeout stops counting when the answer starts, so one
    // that starts and then stalls would outlast it. This one doesn't stop.
    const signal = AbortSignal.timeout(ANSWER_WITHIN_MS);
    return await anthropic.messages.create(request, { signal });
  } catch (e) {
    // The library names its own failures. Anything else is an answer that
    // broke off: it stalled past the deadline, or the connection dropped.
    const failure = e instanceof Anthropic.APIError ? e : { status: undefined, type: null };
    const [unavailable, rejected] = NO_ANSWER[what];
    throw providerFailure(failure, unavailable, rejected);
  }
}

/**
 * Room for a plan and for the reasoning the model does before writing it.
 *
 * Sonnet 5, which writes the plans that follow a rubric, reasons before it
 * answers unless a request tells it not to, and this one does not. That
 * reasoning is never returned, but it is billed as output and it is spent from
 * `max_tokens`. The old 2,000 was sized for the visible plan alone, about 1,500
 * tokens at twenty steps, so a rubric plan could run out partway through its
 * JSON, or before writing any of it. Haiku 4.5, which writes the plans without
 * a rubric, does not reason unless asked, so for those this is only headroom.
 *
 * Nothing here changes what the model writes, since it never sees this number:
 * a plan that fitted before is produced and billed exactly as before.
 *
 * What `private.ai_reservation_cost` sets aside for a plan is sized from this
 * number and the one below, because a call is admitted against that figure
 * before its real cost is known. See migration 20261115120000.
 */
export const BREAKDOWN_MAX_TOKENS = 5000;

/**
 * The input a rubric plan's reservation covers, in tokens.
 *
 * What the student wrote is cut to a number of tokens it is sure not to pass
 * (`clipToTokens`, with the limits in `prompt.ts`), and the instructions and
 * the answer's schema are ours, so this holds for any text. `prompt_test.ts`
 * builds the largest request and fails if it outgrows this number;
 * `plan_reservation_test.sql` checks the reservation pays for this much input
 * and `BREAKDOWN_MAX_TOKENS` of output.
 */
export const BREAKDOWN_INPUT_TOKENS_COVERED = 36000;

export async function generateBreakdown(
  model: string,
  systemPrompt: string,
  userPrompt: string,
): Promise<GenerationResult> {
  let usage: GenerationUsage | null = null;
  try {
    const response = await ask("plan", {
      model,
      max_tokens: BREAKDOWN_MAX_TOKENS,
      // cache_control on the system block: the rubric is identical for every
      // student taking this assessment. Below ~1024 tokens Anthropic will not
      // cache at all, so generic breakdowns simply miss — that is expected.
      system: [{
        type: "text",
        text: systemPrompt,
        cache_control: { type: "ephemeral" },
      }],
      messages: [{ role: "user", content: userPrompt }],
      output_config: {
        format: { type: "json_schema", schema: BREAKDOWN_JSON_SCHEMA },
      },
    });

    usage = readUsage(response.usage);
    // The AI declined the topic. The student's task is as real as it was, so
    // this is an answer that can't be used, not a request to correct: the app
    // removes a task the server answers with 422, and keeps one it answers with
    // 502, on the plan the phone made.
    if (response.stop_reason === "refusal") {
      throw new HttpError(502, "REFUSED", "The AI couldn't plan this one.");
    }

    // Cut off, said out loud, as `gradeWork` does. Checked before the text is
    // looked for: a plan cut off during the reasoning has no text block at all
    // and used to be reported as an empty response, and one cut off partway
    // through as invalid JSON. Either sent whoever read the ledger looking for
    // a prompt or schema fault, when the call had simply run out of room.
    if (response.stop_reason === "max_tokens") {
      console.error("plan truncated at max_tokens — the output cap left no room");
      throw new HttpError(502, "RESPONSE_TRUNCATED", "The plan ran long and was cut off.");
    }

    const block = response.content.find((b) => b.type === "text");
    if (!block || block.type !== "text") {
      throw new HttpError(502, "EMPTY_RESPONSE", "The answer came back empty.");
    }

    let raw: unknown;
    try {
      raw = JSON.parse(block.text);
    } catch {
      throw new HttpError(502, "MALFORMED_RESPONSE", "The answer came back unreadable.");
    }

    if (!usage) {
      throw new HttpError(502, "INVALID_PROVIDER_USAGE", "The answer came back incomplete.");
    }
    return { raw, model, ...usage };
  } catch (e) {
    if (e instanceof ProviderResponseError) throw e;
    if (e instanceof HttpError) throw new ProviderResponseError(e, usage);
    if (usage) {
      throw new ProviderResponseError(
        new HttpError(502, "MALFORMED_RESPONSE", "The answer came back unreadable."),
        usage,
      );
    }
    throw e;
  }
}

/**
 * Mark a piece of work against a rubric.
 *
 * `max_tokens` is generous where the breakdown's is not: useful feedback on an
 * essay is genuinely long, and truncating it mid-criterion would produce a
 * grade with half its reasons missing.
 *
 * A refusal is surfaced as a refusal rather than dressed up as a server error.
 * The student pasted the text; they are owed a straight answer about why it was
 * not marked.
 */
export async function gradeWork(
  systemPrompt: string,
  userPrompt: string,
  /** The caller passes `GRADE_MODEL`; recorded on the usage row as billed. */
  model: string,
): Promise<GenerationResult> {
  let usage: GenerationUsage | null = null;
  try {
    const response = await ask("marking", {
      model,
      // Sized to the *bounded* output, not to a round number.
      //
      // 4,000 was under it and this failed against the live endpoint: a
      // three-criterion history rubric asked for band distances truncated
      // mid-object, and truncated JSON does not parse, so a full marking call was
      // spent to return "Model output was not valid JSON". The normaliser caps
      // a comment at 1,200 characters and a quote at 400, so eight criteria is
      // ~3,400 tokens, feedback ~1,000, three improvements ~450. 8,000 clears
      // that with room and costs nothing extra — max_tokens is a ceiling, and
      // billing is on what is actually written.
      max_tokens: 8000,
      system: [{ type: "text", text: systemPrompt, cache_control: { type: "ephemeral" } }],
      messages: [{ role: "user", content: userPrompt }],
      output_config: {
        format: { type: "json_schema", schema: GRADE_JSON_SCHEMA },
      },
    });

    usage = readUsage(response.usage);
    if (response.stop_reason === "refusal") {
      throw new HttpError(422, "REFUSED", "Albus could not mark this work.");
    }

    // Truncation, said out loud.
    //
    // Without this it arrives as "not valid JSON", which sends whoever reads
    // the log looking for a schema bug — the output was perfectly well formed
    // right up to the token it was cut off at. Distinguishing the two is the
    // difference between a five-minute fix and an afternoon.
    if (response.stop_reason === "max_tokens") {
      console.error("grading truncated at max_tokens — output cap is too low for this rubric");
      throw new HttpError(502, "RESPONSE_TRUNCATED", "Marking ran long and was cut off.");
    }

    const block = response.content.find((b) => b.type === "text");
    if (!block || block.type !== "text") {
      throw new HttpError(502, "EMPTY_RESPONSE", "The answer came back empty.");
    }

    let raw: unknown;
    try {
      raw = JSON.parse(block.text);
    } catch {
      throw new HttpError(502, "MALFORMED_RESPONSE", "The answer came back unreadable.");
    }

    if (!usage) {
      throw new HttpError(502, "INVALID_PROVIDER_USAGE", "The answer came back incomplete.");
    }
    return { raw, model, ...usage };
  } catch (e) {
    if (e instanceof ProviderResponseError) throw e;
    if (e instanceof HttpError) throw new ProviderResponseError(e, usage);
    if (usage) {
      throw new ProviderResponseError(
        new HttpError(502, "MALFORMED_RESPONSE", "The answer came back unreadable."),
        usage,
      );
    }
    throw e;
  }
}
