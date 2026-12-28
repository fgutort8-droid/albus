import { assertEquals } from "jsr:@std/assert@1";

const PROVIDER_STATUS: Record<string, number> = {
  "rejected": 400,
  "rate-limit": 429,
  "overloaded": 529,
  "overloaded-503": 503,
  "server-error": 503,
};
/** Turned away before a model ran, so nothing was used and nothing is owed. */
const TURNED_AWAY = ["rejected", "rate-limit", "overloaded", "overloaded-503"];
/** May have reached the model, so what it used is unknown. */
const UNKNOWN = ["transport", "server-error", "stalled", "stalled-error", "broke-off"];

Deno.test("provider response accounting survives unusable results without logging provider text", async (t) => {
  const env = {
    SUPABASE_URL: "https://unit.invalid",
    SUPABASE_ANON_KEY: "unit-anon",
    SUPABASE_SERVICE_ROLE_KEY: "unit-service",
    ANTHROPIC_API_KEY: "unit-provider",
  };
  const previous = Object.fromEntries(Object.keys(env).map((k) => [k, Deno.env.get(k)]));
  const originalFetch = globalThis.fetch;
  const originalServe = Deno.serve;
  const originalError = console.error;
  const originalTimeout = AbortSignal.timeout;
  const handlers: ((r: Request) => Promise<Response>)[] = [];
  const calls: { name: string; args: Record<string, unknown> }[] = [];
  const logs: string[] = [];
  const providerRequests: Record<string, unknown>[] = [];
  const deadlines: number[] = [];
  let mode = "refusal";
  let providerCalls = 0;
  const usage = {
    input_tokens: 90000,
    output_tokens: 20,
    cache_creation_input_tokens: 4000,
    cache_read_input_tokens: 5000,
  };
  const reply = (value: unknown, status = 200) =>
    new Response(JSON.stringify(value), {
      status,
      headers: { "content-type": "application/json" },
    });
  try {
    for (const [k, v] of Object.entries(env)) Deno.env.set(k, v);
    console.error = (...args) => logs.push(args.map(String).join(" "));
    Deno.serve = ((h: (r: Request) => Promise<Response>) => {
      handlers.push(h);
      return {};
    }) as typeof Deno.serve;
    globalThis.fetch = async (input, init) => {
      const request = new Request(input, init);
      const url = new URL(request.url);
      if (url.hostname === "api.anthropic.com") {
        providerCalls++;
        providerRequests.push(await request.clone().json());
        if (mode === "transport") throw new Error("SENTINEL_STUDENT_CONTENT");
        // The answer starts at once and then nothing more comes, or its
        // connection drops.
        if (mode.startsWith("stalled") || mode === "broke-off") {
          const signal = init?.signal;
          const body = new ReadableStream({
            start(stream) {
              stream.enqueue(new TextEncoder().encode('{"id":"unit","content":[{"SENTINEL'));
              if (mode === "broke-off") stream.error(new TypeError("SENTINEL_STUDENT_CONTENT"));
              signal?.addEventListener("abort", () => stream.error(signal.reason));
            },
          });
          return new Response(body, {
            status: mode === "stalled-error" ? 500 : 200,
            headers: { "content-type": "application/json" },
          });
        }
        if (mode in PROVIDER_STATUS) {
          return reply({
            type: "error",
            error: {
              type: mode.startsWith("overloaded")
                ? "overloaded_error"
                : mode === "server-error"
                ? "api_error"
                : "invalid_request_error",
              message: "SENTINEL_STUDENT_CONTENT",
            },
          }, PROVIDER_STATUS[mode]);
        }
        return reply({
          id: "unit",
          type: "message",
          role: "assistant",
          model: "unit-model",
          // Cut off while still reasoning: the reasoning comes back as a block
          // with no text in it, and there is no text block at all.
          content: mode === "empty"
            ? []
            : mode === "truncated-reasoning"
            ? [{ type: "thinking", thinking: "", signature: "unit" }]
            : [{
              type: "text",
              text: mode === "malformed" ? "SENTINEL_STUDENT_CONTENT" : '{"ok":true}',
            }],
          stop_reason: mode === "refusal"
            ? "refusal"
            : mode.startsWith("truncated")
            ? "max_tokens"
            : "end_turn",
          usage: mode === "invalid-usage" ? { ...usage, input_tokens: -1 } : usage,
        });
      }
      if (url.hostname !== "unit.invalid") throw new Error("Unexpected network destination");
      if (url.pathname === "/auth/v1/user") {
        return reply({ id: "a9700000-0000-4000-8000-000000000001", is_anonymous: true });
      }
      if (url.pathname === "/rest/v1/plans") return reply({ active_tasks: null });
      if (url.pathname === "/rest/v1/gradings") return reply(null);
      if (url.pathname.startsWith("/rest/v1/rpc/")) {
        const name = url.pathname.split("/").at(-1)!;
        calls.push({ name, args: await request.json() });
        return reply(
          name === "effective_tier"
            ? "pro"
            : name === "check_and_record_ai_usage"
            ? "a9700000-0000-4000-8000-000000000002"
            : true,
        );
      }
      throw new Error("Unexpected request path: " + url.pathname);
    };
    await import("../breakdown/index.ts");
    await import("../grade/index.ts");
    for (const endpoint of [0, 1]) {
      for (
        const failure of [
          "refusal",
          "malformed",
          "empty",
          "truncated",
          "truncated-reasoning",
          "transport",
          "rejected",
          "rate-limit",
          "overloaded",
          "overloaded-503",
          "server-error",
          "stalled",
          "stalled-error",
          "broke-off",
        ]
      ) {
        await t.step(`${endpoint === 0 ? "planning" : "grading"}: ${failure}`, async () => {
          mode = failure;
          calls.length = 0;
          logs.length = 0;
          deadlines.length = 0;
          providerCalls = 0;
          // The real deadline, only sooner.
          AbortSignal.timeout = (ms) => {
            deadlines.push(ms);
            return originalTimeout.call(AbortSignal, failure.startsWith("stalled") ? 50 : ms);
          };
          const body = endpoint === 0
            ? {
              title: "Unit assignment",
              task_type: "essay",
              deadline: "2027-01-01",
              estimated_minutes: 60,
            }
            : { work: "Synthetic student work for a local accounting test. ".repeat(10) };
          const response = await handlers[endpoint](
            new Request("https://unit.invalid/function", {
              method: "POST",
              headers: { Authorization: "Bearer unit-token", "content-type": "application/json" },
              body: JSON.stringify(body),
            }),
          );
          assertEquals(response.status >= 400, true);
          const answer = await response.text();
          assertEquals(answer.includes("SENTINEL_STUDENT_CONTENT"), false);
          assertEquals(providerCalls, 1, "one reservation must permit only one provider request");
          // An Edge Function has 150 seconds to answer in, whatever the AI does.
          assertEquals(deadlines.length, 1);
          assertEquals(deadlines[0] < 150_000, true);
          const writes = calls.filter((c) => c.name === "finalize_ai_usage");
          assertEquals(writes.length, 1);
          // Unknown keeps the whole reservation for a day; zero gives it back.
          // Giving back one that may have been spent would lose real money, and
          // holding one that was turned away stops everybody else's AI.
          const used = UNKNOWN.includes(failure)
            ? [null, null, null, null]
            : TURNED_AWAY.includes(failure)
            ? [0, 0, 0, 0]
            : [90000, 20, 4000, 5000];
          assertEquals(writes[0].args.p_state, "failed");
          assertEquals([
            writes[0].args.p_input_tokens,
            writes[0].args.p_output_tokens,
            writes[0].args.p_cache_write_tokens,
            writes[0].args.p_cache_read_tokens,
          ], used);
          if (UNKNOWN.includes(failure)) {
            assertEquals(response.status, 503);
            assertEquals(JSON.parse(answer).error, "UPSTREAM_UNAVAILABLE");
          }
          // The app removes a task the server answers with 422 and keeps one it
          // answers with 502. The AI declining to plan a task is no reason to
          // take it away; a marking it declines has nothing to keep.
          if (failure === "refusal") {
            assertEquals(response.status, endpoint === 0 ? 502 : 422);
            assertEquals(JSON.parse(answer).error, "REFUSED");
            assertEquals(writes[0].args.p_failure_code, "REFUSED");
          }
          // A call that ran out of room is named as that, to the phone and in
          // the ledger, on both endpoints and wherever it was cut. Planning
          // used to report it as an empty or a malformed answer.
          if (failure.startsWith("truncated")) {
            assertEquals(JSON.parse(answer).error, "RESPONSE_TRUNCATED");
            assertEquals(writes[0].args.p_failure_code, "RESPONSE_TRUNCATED");
            assertEquals(logs.some((line) => line.includes("truncated at max_tokens")), true);
          }
          assertEquals(JSON.stringify(writes).includes("SENTINEL_STUDENT_CONTENT"), false);
          assertEquals(logs.join(" ").includes("SENTINEL_STUDENT_CONTENT"), false);
        });
      }
    }
    await t.step("invalid usage retains the reservation instead of recording zero", async () => {
      mode = "invalid-usage";
      calls.length = 0;
      const response = await handlers[0](
        new Request("https://unit.invalid/function", {
          method: "POST",
          headers: { Authorization: "Bearer unit-token", "content-type": "application/json" },
          body: JSON.stringify({
            title: "Unit assignment",
            deadline: "2027-01-01",
            estimated_minutes: 60,
          }),
        }),
      );
      assertEquals(response.status, 502);
      const write = calls.find((c) => c.name === "finalize_ai_usage")!;
      assertEquals(write.args.p_input_tokens, null);
      assertEquals(write.args.p_output_tokens, null);
      assertEquals(write.args.p_failure_code, "INVALID_PROVIDER_USAGE");
    });
    await t.step(
      "a request that could never be saved is refused or cleaned before it costs anything",
      async () => {
        mode = "refusal";
        const send = (endpoint: number, body: Record<string, unknown>) =>
          handlers[endpoint](
            new Request("https://unit.invalid/function", {
              method: "POST",
              headers: { Authorization: "Bearer unit-token", "content-type": "application/json" },
              body: JSON.stringify(body),
            }),
          );
        const plan = (body: Record<string, unknown>) =>
          send(0, {
            title: "Unit assignment",
            deadline: new Date(Date.now() + 86_400_000).toISOString(),
            estimated_minutes: 60,
            ...body,
          });
        for (
          const deadline of [
            "+275760-09-13T00:00:00Z",
            "+010000-01-01T00:00:00Z",
            "0000-06-01T00:00:00Z",
            "-000099-01-01T00:00:00Z",
          ]
        ) {
          providerCalls = 0;
          const response = await plan({ deadline });
          assertEquals(response.status, 422);
          assertEquals((await response.json()).error, "INVALID_DEADLINE");
          assertEquals(providerCalls, 0);
        }
        // The app removes a task whose plan is refused with 422, and lets the
        // student pick any year: a date that can be saved is planned.
        for (const deadline of ["2045-06-01T10:00:00Z", "9999-12-31T23:00:00Z"]) {
          providerCalls = 0;
          const response = await plan({ deadline });
          assertEquals((await response.json()).error, "REFUSED");
          assertEquals(providerCalls, 1);
        }
        const odd = await plan({ task_type: "SENTINEL_TYPE" });
        assertEquals(odd.status, 422);
        assertEquals((await odd.text()).includes("SENTINEL_TYPE"), false);

        providerRequests.length = 0;
        await (await plan({ title: "Essay\u0000 on\u202E maps", notes: "Two\nlines\u0000 \uD83D" }))
          .body
          ?.cancel();
        const sent = JSON.stringify(providerRequests[0].messages);
        assertEquals(sent.includes("Essay on maps"), true);
        assertEquals(sent.includes("Two\\nlines"), true);
        assertEquals(/\\u0000|\\ud83d|\u202E/i.test(sent), false);

        // A marking's title is one line, whatever kind of line break is in it.
        providerRequests.length = 0;
        await (await send(1, {
          title: "Essay\u0085 on\f maps",
          work: "Synthetic student work. ".repeat(10),
        })).body?.cancel();
        assertEquals(
          JSON.stringify(providerRequests[0].messages).includes("Essay on maps"),
          true,
        );
      },
    );
    await t.step("a plan request leaves room for the model's reasoning", async () => {
      mode = "success";
      providerRequests.length = 0;
      const { BREAKDOWN_MAX_TOKENS, generateBreakdown } = await import("../_shared/anthropic.ts");
      await generateBreakdown("unit-model", "Synthetic system", "Synthetic task");
      assertEquals(providerRequests.length, 1);
      assertEquals(providerRequests[0].max_tokens, BREAKDOWN_MAX_TOKENS);
      // A twenty-step plan is about 1,500 tokens, and the reasoning before it
      // is spent from the same allowance. 2,000 left it almost none.
      assertEquals(BREAKDOWN_MAX_TOKENS >= 2 * 1500, true);
      // Not sent, so the models keep their own defaults. Sending either would
      // change what they write, which nothing here has measured.
      assertEquals("thinking" in providerRequests[0], false);
      assertEquals("effort" in ((providerRequests[0].output_config ?? {}) as object), false);
    });
    await t.step("valid structured output retains all token fields", async () => {
      mode = "success";
      const { generateBreakdown } = await import("../_shared/anthropic.ts");
      const result = await generateBreakdown("unit-model", "Synthetic system", "Synthetic task");
      assertEquals(result.raw, { ok: true });
      assertEquals([
        result.inputTokens,
        result.outputTokens,
        result.cacheWriteTokens,
        result.cacheReadTokens,
      ], [90000, 20, 4000, 5000]);
    });
  } finally {
    AbortSignal.timeout = originalTimeout;
    globalThis.fetch = originalFetch;
    Deno.serve = originalServe;
    console.error = originalError;
    for (const [k, v] of Object.entries(previous)) {
      v === undefined ? Deno.env.delete(k) : Deno.env.set(k, v);
    }
  }
});
