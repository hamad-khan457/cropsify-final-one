/**
 * The assistant's language model, through OpenRouter (an OpenAI-compatible API that
 * routes to many providers, so the model is a setting, not code).
 *
 *   OPENROUTER_API_KEY          required for real answers; never logged or returned
 *   ASSISTANT_MODEL             e.g. a Claude, GPT or Gemini slug from openrouter.ai/models;
 *                               default openrouter/auto (OpenRouter picks)
 *   ASSISTANT_FALLBACK_MODEL    tried once if the first model fails before any text arrives
 *   ASSISTANT_REWRITE_MODEL     the cheap call that rewrites a question for search;
 *                               default the fallback, else the main model
 *   ASSISTANT_LLM_TIMEOUT_MS    per call, default 30000
 *   ASSISTANT_LLM=fake          a deterministic stand-in (tests, demos without a key)
 *
 * Only what the caller puts in `messages` leaves the server. The assistant service
 * builds them from the question, retrieved passages and farm figures - never a user's
 * CNIC, phone or email.
 */
const BASE_URL = (process.env.OPENROUTER_BASE_URL || 'https://openrouter.ai/api/v1').replace(/\/+$/, '');
const TIMEOUT_MS = () => parseInt(process.env.ASSISTANT_LLM_TIMEOUT_MS || '30000', 10);

const models = () => {
  const main = process.env.ASSISTANT_MODEL || 'openrouter/auto';
  const fallback = process.env.ASSISTANT_FALLBACK_MODEL || null;
  return { main, fallback, rewrite: process.env.ASSISTANT_REWRITE_MODEL || fallback || main };
};

const isFake = () => (process.env.ASSISTANT_LLM || '').toLowerCase() === 'fake';
const configured = () => isFake() || Boolean((process.env.OPENROUTER_API_KEY || '').trim());

function llmError(message, statusCode = 502, code = 'LLM_FAILED') {
  return Object.assign(new Error(message), { statusCode, expose: true, code });
}

// ---------------------------------------------------------------------------
// The fake: answers from what it was given, so tests can assert on the pipeline
// ---------------------------------------------------------------------------

let fakeResponder = null;

/**
 * Replace the fake's answer (tests). `fn({ messages, json })` returns a string.
 * With none set, the fake cites the first passage it was shown, or says it has none.
 */
function setFakeResponder(fn) { fakeResponder = fn; }

function defaultFake({ messages, json }) {
  const last = messages[messages.length - 1]?.content || '';
  if (json) return JSON.stringify({ en: last, ur: last });
  const system = messages.find((m) => m.role === 'system')?.content || '';
  return /\[1\]/.test(system) ? 'According to the guide, follow the recommended practice [1].'
    : 'The knowledge base does not cover this.';
}

async function fakeChat({ messages, json, onToken }) {
  const text = (fakeResponder || defaultFake)({ messages, json });
  if (onToken) for (const piece of text.match(/\S+\s*/g) || []) onToken(piece);
  return { text, model: 'fake', usage: { prompt: 0, completion: 0 } };
}

// ---------------------------------------------------------------------------
// OpenRouter
// ---------------------------------------------------------------------------

async function* sseData(body) {
  const decoder = new TextDecoder();
  let buffer = '';
  for await (const chunk of body) {
    buffer += decoder.decode(chunk, { stream: true });
    let nl;
    while ((nl = buffer.indexOf('\n')) >= 0) {
      const line = buffer.slice(0, nl).trim();
      buffer = buffer.slice(nl + 1);
      if (line.startsWith('data:')) yield line.slice(5).trim();   // ": comments" are keep-alives
    }
  }
}

async function callOnce(model, { messages, maxTokens, temperature, json, onToken }) {
  const started = Date.now();
  let res;
  try {
    res = await fetch(`${BASE_URL}/chat/completions`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${process.env.OPENROUTER_API_KEY}`,
        'Content-Type': 'application/json',
        'X-Title': 'Cropsify',
      },
      body: JSON.stringify({
        model, messages, max_tokens: maxTokens, temperature, stream: true,
        ...(json ? { response_format: { type: 'json_object' } } : {}),
      }),
      signal: AbortSignal.timeout(TIMEOUT_MS()),
    });
  } catch (err) {
    throw Object.assign(llmError('The assistant could not reach its language model.', 503), {
      retryable: true, cause: err.name });
  }
  if (!res.ok) {
    const detail = (await res.text()).slice(0, 300);
    // The body names the problem (quota, unknown model); it never contains the key.
    console.error('[llm] OpenRouter', res.status, model, detail);
    throw Object.assign(llmError(res.status === 401
      ? 'The assistant is misconfigured (language model key rejected).'
      : 'The assistant\'s language model failed.'), { retryable: res.status !== 401, status: res.status });
  }

  let text = '';
  let usage = null;
  let streamed = false;
  try {
    for await (const data of sseData(res.body)) {
      if (data === '[DONE]') break;
      let event;
      try { event = JSON.parse(data); } catch { continue; }
      if (event.error) throw llmError(`The assistant's language model failed: ${event.error.message || 'error'}`);
      const piece = event.choices?.[0]?.delta?.content;
      if (piece) {
        text += piece;
        streamed = true;
        if (onToken) onToken(piece);
      }
      if (event.usage) usage = event.usage;
    }
  } catch (err) {
    // Text already shown to the user cannot be retried on another model.
    throw Object.assign(err.statusCode ? err : llmError('The assistant\'s answer was cut off.'),
      { retryable: !streamed });
  }
  return {
    text, model,
    usage: { prompt: usage?.prompt_tokens ?? null, completion: usage?.completion_tokens ?? null },
    latencyMs: Date.now() - started,
  };
}

/**
 * One chat completion, streamed to `onToken` as it arrives.
 * @returns {Promise<{text, model, usage: {prompt, completion}}>}
 */
async function chat({ messages, purpose = 'answer', maxTokens = 700, temperature = 0.2, json = false,
  onToken } = {}) {
  if (isFake()) return fakeChat({ messages, json, onToken });
  if (!configured()) throw llmError('The assistant is not configured (OPENROUTER_API_KEY).', 503, 'LLM_NOT_CONFIGURED');
  const { main, fallback, rewrite } = models();
  const first = purpose === 'rewrite' ? rewrite : main;
  try {
    return await callOnce(first, { messages, maxTokens, temperature, json, onToken });
  } catch (err) {
    const second = purpose === 'rewrite' ? main : fallback;
    if (!err.retryable || !second || second === first) throw err;
    console.error('[llm] falling back from', first, 'to', second);
    return callOnce(second, { messages, maxTokens, temperature, json, onToken });
  }
}

/** For the admin Integrations check: a one-token call, the model's name, never the key. */
async function healthCheck() {
  if (isFake()) return 'Fake language model (ASSISTANT_LLM=fake)';
  const out = await chat({ messages: [{ role: 'user', content: 'Reply with OK.' }], maxTokens: 3 });
  return `Answered by ${out.model}`;
}

module.exports = { chat, configured, isFake, models, setFakeResponder, healthCheck };
