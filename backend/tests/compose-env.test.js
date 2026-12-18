/**
 * Every setting a service reads from the environment must be passed to it by
 * docker-compose.yml. The compose file has no env_file, so a container sees only
 * the variables its `environment:` block names; a setting the code reads but compose
 * leaves out can be written in .env and still never reach the service, which then
 * silently runs on the default in the code.
 *
 * No database: this reads source files and docker-compose.yml only.
 */
const fs = require('fs');
const path = require('path');

const ROOT = path.join(__dirname, '..', '..');

// Read by the code but deliberately not passed by compose.
const NOT_PASSED = {
  backend: [
    'AWS_REGION', // the AWS SDK's own fallback for S3_REGION; S3 users set S3_REGION
    'SMTP_FROM',  // older name for EMAIL_FROM, which compose always sets
  ],
};

const SERVICES = {
  backend: {
    dirs: ['backend/src'],
    files: ['backend/server.js', 'backend/seed-admin.js'],
    patterns: [/process\.env\.([A-Z][A-Z0-9_]*)/g, /process\.env\[\s*['"]([A-Z][A-Z0-9_]*)['"]\s*\]/g],
    ext: '.js',
    dockerfile: 'backend/Dockerfile',
  },
  'agro-service': { dirs: ['cropsify-agro-service/app'], ext: '.py', dockerfile: 'cropsify-agro-service/Dockerfile' },
  'satellite-service': { dirs: ['ml/satellite-service/app'], ext: '.py', dockerfile: 'ml/satellite-service/Dockerfile' },
  'assistant-service': { dirs: ['ml/assistant-service/app'], ext: '.py', dockerfile: 'ml/assistant-service/Dockerfile' },
};

const PY_PATTERNS = [
  /os\.getenv\(\s*['"]([A-Z][A-Z0-9_]*)['"]/g,
  /os\.environ\.get\(\s*['"]([A-Z][A-Z0-9_]*)['"]/g,
  /os\.environ\[\s*['"]([A-Z][A-Z0-9_]*)['"]\s*\]/g,
  // Feature flags read through config.flag("NAME") or a NAME_FLAG = "NAME" constant.
  /\bflag\(\s*['"]([A-Z][A-Z0-9_]*)['"]/g,
  /[A-Z_]+_FLAG\s*=\s*['"]([A-Z][A-Z0-9_]*)['"]/g,
];

function walk(dir, ext, out = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      if (!['node_modules', '__pycache__', 'tests'].includes(entry.name)) walk(p, ext, out);
    } else if (entry.name.endsWith(ext)) {
      out.push(p);
    }
  }
  return out;
}

function variablesRead(svc) {
  const { dirs, files = [], patterns = PY_PATTERNS, ext } = SERVICES[svc];
  const paths = [
    ...dirs.flatMap((d) => walk(path.join(ROOT, d), ext)),
    ...files.map((f) => path.join(ROOT, f)),
  ];
  const names = new Set();
  for (const file of paths) {
    const text = fs.readFileSync(file, 'utf8');
    for (const re of patterns) for (const m of text.matchAll(re)) names.add(m[1]);
  }
  return names;
}

/**
 * Per service, the names in its `environment:` block and in its `build: args:` block
 * of a compose file.
 */
function parseCompose(file) {
  const env = {};
  const args = {};
  let service = null;
  let block = null; // 'env' | 'args' | null
  for (const line of fs.readFileSync(path.join(ROOT, file), 'utf8').split(/\r?\n/)) {
    if (/^\s*(#|$)/.test(line)) continue;
    const svc = line.match(/^ {2}([a-z][a-z0-9-]*):\s*$/);
    if (svc) { service = svc[1]; block = null; env[service] = new Set(); args[service] = new Set(); continue; }
    if (/^ {4}environment:\s*$/.test(line)) { block = 'env'; continue; }
    if (/^ {6}args:\s*$/.test(line)) { block = 'args'; continue; }
    if (/^ {0,4}\S/.test(line) || (block === 'args' && /^ {6}\S/.test(line))) block = null;
    const env6 = block === 'env' && line.match(/^ {6}([A-Z][A-Z0-9_]*):/);
    const arg8 = block === 'args' && line.match(/^ {8}([A-Z][A-Z0-9_]*):/);
    if (env6) env[service].add(env6[1]);
    if (arg8) args[service].add(arg8[1]);
  }
  return { env, args };
}

/** Build arguments a Dockerfile copies into the image's environment (ENV NAME=${NAME}). */
function argsCopiedToEnv(dockerfile) {
  const text = fs.readFileSync(path.join(ROOT, dockerfile), 'utf8');
  return new Set([...text.matchAll(/\b([A-Z][A-Z0-9_]*)=\$\{\1\}/g)].map((m) => m[1]));
}

// Secrets: compose has no fallback for them (${NAME:?...}), and .env.example leaves them empty.
const SECRETS = ['DB_PASSWORD', 'AGRO_DB_PASSWORD', 'ASSISTANT_DB_PASSWORD', 'JWT_ACCESS_SECRET',
  'JWT_REFRESH_SECRET', 'AGRO_RECOMMEND_TOKEN', 'AGRO_ADMIN_TOKEN', 'ASSISTANT_SERVICE_TOKEN',
  'SATELLITE_SERVICE_TOKEN'];

/** NAME=value lines of an env file. */
function envFile(file) {
  const out = {};
  for (const line of fs.readFileSync(path.join(ROOT, file), 'utf8').split(/\r?\n/)) {
    const m = line.match(/^([A-Z][A-Z0-9_]*)=(.*)$/);
    if (m) out[m[1]] = m[2];
  }
  return out;
}

/** Every ${NAME...} a compose file reads from .env, with its first operator and default. */
function composeInterpolations(file) {
  const found = new Map();
  const text = fs.readFileSync(path.join(ROOT, file), 'utf8');
  for (const m of text.matchAll(/\$\{([A-Z][A-Z0-9_]*)(?:(:?[-?])([^}]*))?\}/g)) {
    if (!found.has(m[1])) found.set(m[1], { op: m[2] || null, value: m[3] ?? null });
  }
  return found;
}

describe('docker-compose.yml passes every setting the services read', () => {
  const { env: compose, args: buildArgs } = parseCompose('docker-compose.yml');

  test.each(Object.keys(SERVICES))('%s', (svc) => {
    const read = variablesRead(svc);
    expect(read.size).toBeGreaterThan(0); // the scan found the service's settings at all
    // Passed at run time, or at build time through a build argument the image keeps.
    const copied = argsCopiedToEnv(SERVICES[svc].dockerfile);
    const passed = new Set([
      ...(compose[svc] || []),
      ...[...(buildArgs[svc] || [])].filter((a) => copied.has(a)),
    ]);
    const skipped = new Set(NOT_PASSED[svc] || []);
    const missing = [...read].filter((v) => !passed.has(v) && !skipped.has(v)).sort();
    expect(missing).toEqual([]);
  });

  test('every secret is required: no fallback a public repository would publish', () => {
    const text = fs.readFileSync(path.join(ROOT, 'docker-compose.yml'), 'utf8');
    for (const name of SECRETS) {
      const uses = [...text.matchAll(new RegExp(`\\$\\{${name}(:?[-?])?`, 'g'))];
      expect({ name, used: uses.length > 0 }).toEqual({ name, used: true });
      // Every use is ${NAME:?...}: compose stops instead of starting with a default.
      expect({ name, ops: uses.map((m) => m[1]) }).toEqual({ name, ops: uses.map(() => ':?') });
    }
  });

  test('.env.example lists every setting compose reads, and no secret value', () => {
    const example = envFile('.env.example');
    const reads = composeInterpolations('docker-compose.yml');
    const missing = [...reads.keys()].filter((k) => !(k in example)).sort();
    expect(missing).toEqual([]);
    const filledSecrets = SECRETS.filter((k) => example[k]);
    expect(filledSecrets).toEqual([]);
  });

  test('a value in .env.example is the one compose falls back to, unless marked "Suggested"', () => {
    // Suggested on purpose, each with a comment saying what the fallback is.
    const SUGGESTED = ['ASSISTANT_MODEL', 'ASSISTANT_FALLBACK_MODEL', 'ASSISTANT_REWRITE_MODEL',
      'GEE_SERVICE_ACCOUNT_KEY_FILE'];
    const example = envFile('.env.example');
    const differs = [...composeInterpolations('docker-compose.yml')]
      .filter(([k, d]) => d.op === ':-' && k in example && example[k] !== d.value && !SUGGESTED.includes(k))
      .map(([k, d]) => `${k}: example ${example[k]} / compose ${d.value}`);
    expect(differs).toEqual([]);
  });

  test('the parser sees known settings (guards the test itself)', () => {
    expect(compose.backend.has('PII_ENCRYPTION_KEY')).toBe(true);
    expect(compose.backend.has('ASSISTANT_RATE_PER_MINUTE')).toBe(true);
    expect(compose['assistant-service'].has('LLM_TIMEOUT_S')).toBe(true);
    expect(buildArgs['assistant-service'].has('KB_EMBED_MODEL')).toBe(true);
    expect(argsCopiedToEnv('ml/assistant-service/Dockerfile').has('KB_RERANK_MODEL')).toBe(true);
    expect(variablesRead('assistant-service').has('ASSISTANT_USE_TWINS')).toBe(true);
    expect(variablesRead('backend').has('SATELLITE_EDGE_TRIM_M')).toBe(true);
  });
});
