// Pesquisa de satisfação · código comum das Edge Functions pesq-*.
// O salt (PESQ_SALT) vive só em `supabase secrets`. Daqui saem os HMAC de WhatsApp,
// CPF, chave da resposta e os tokens assinados de aluno/turma.
import { createClient } from "jsr:@supabase/supabase-js@2";

export const ORIGENS = [
  "https://pesquisa.cnataquara.com.br",
  "https://app.cnaqueimados.com.br",
  "https://app.cnajardimamerica.com.br",
  "http://localhost:8000",
  "http://127.0.0.1:8000",
];

export function cors(req: Request): Record<string, string> {
  const o = req.headers.get("origin") || "";
  return {
    "Access-Control-Allow-Origin": ORIGENS.includes(o) ? o : ORIGENS[0],
    "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info, x-pesq-ticket, x-crm-token",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
}

export function json(req: Request, body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors(req), "Content-Type": "application/json; charset=utf-8" },
  });
}

export function db() {
  return createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false },
  });
}

export async function rpc<T = any>(fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await db().rpc(fn, args);
  if (error) {
    // Só códigos curtos das funções pesq_srv_* chegam ao navegador; o resto fica no log.
    if (/^[a-z_]{3,40}$/.test(error.message || "")) throw new ErroPublico(error.message, 400);
    console.error(fn, error);
    throw new ErroPublico("erro_banco", 500);
  }
  return data as T;
}

export class ErroPublico extends Error {
  constructor(msg: string, public status = 400) { super(msg); }
}

const enc = new TextEncoder();
const hex = (b: ArrayBuffer) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");

function salt(): string {
  const s = Deno.env.get("PESQ_SALT");
  if (!s || s.length < 32) throw new ErroPublico("servidor_sem_salt", 500);
  return s;
}

async function hmacRaw(key: string | Uint8Array, msg: string): Promise<ArrayBuffer> {
  const k = await crypto.subtle.importKey("raw", (typeof key === "string" ? enc.encode(key) : key) as BufferSource,
    { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return crypto.subtle.sign("HMAC", k, enc.encode(msg));
}

// Chave da rodada derivada do salt: cada rodada tem hashes próprios.
const chavesRodada = new Map<string, Uint8Array>();
async function chaveRodada(rodada: string): Promise<Uint8Array> {
  let k = chavesRodada.get(rodada);
  if (!k) { k = new Uint8Array(await hmacRaw(salt(), "rodada:" + rodada)); chavesRodada.set(rodada, k); }
  return k;
}

export async function hmac(rodada: string, msg: string): Promise<string> {
  return hex(await hmacRaw(await chaveRodada(rodada), msg));
}

export async function sha256(s: string): Promise<string> {
  return hex(await crypto.subtle.digest("SHA-256", enc.encode(s)));
}

export async function ipHash(req: Request): Promise<string> {
  const ip = (req.headers.get("x-forwarded-for") || "").split(",")[0].trim() || "?";
  return hex(await hmacRaw(salt(), "ip:" + ip)).slice(0, 32);
}

export function aleatorio(n = 32): string {
  const b = new Uint8Array(n); crypto.getRandomValues(b); return hex(b.buffer);
}

// Mesmo padrão de crm_wa_chave: dígitos, sem DDI 55, DDD + últimos 8.
export function waChave(v: unknown): string | null {
  let d = String(v ?? "").replace(/\D/g, "");
  if (d.length >= 12 && d.startsWith("55")) d = d.slice(2);
  if (d.length < 10) return null;
  return d.slice(0, 2) + d.slice(-8);
}

export function cpfLimpo(v: unknown): string | null {
  const d = String(v ?? "").replace(/\D/g, "");
  if (d.length !== 11 || /^(\d)\1{10}$/.test(d)) return null;
  const dv = (n: number) => {
    let s = 0; for (let i = 0; i < n; i++) s += Number(d[i]) * (n + 1 - i);
    const r = (s * 10) % 11; return r === 10 ? 0 : r;
  };
  return dv(9) === Number(d[9]) && dv(10) === Number(d[10]) ? d : null;
}

// Hashes que identificam um aluno na base (iguais na importação e na busca).
export const hashWa = (rodada: string, k: string) => hmac(rodada, "wa:" + k);
export const hashCpf = (rodada: string, cpf: string) => hmac(rodada, "cpf:" + cpf);
// Chave da resposta: prefixo diferente do hash da base, para a resposta não casar com a base no banco.
export const chaveResposta = (rodada: string, k: string) => hmac(rodada, "resp:wa:" + k);

// Token assinado de aluno (ou de turma escolhida), preso à resposta.
type TokAluno = { r: string; b?: string; t?: string; n?: string; p?: number };
const b64 = (s: string) => btoa(unescape(encodeURIComponent(s))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const unb64 = (s: string) => decodeURIComponent(escape(atob(s.replace(/-/g, "+").replace(/_/g, "/"))));

export async function tokenAssinar(rodada: string, t: TokAluno): Promise<string> {
  const p = b64(JSON.stringify(t));
  return p + "." + (await hmac(rodada, "tok:" + p)).slice(0, 32);
}

export async function tokenLer(rodada: string, resposta: string, tok: unknown): Promise<TokAluno> {
  const [p, s] = String(tok ?? "").split(".");
  if (!p || !s || (await hmac(rodada, "tok:" + p)).slice(0, 32) !== s) throw new ErroPublico("token_invalido");
  const t = JSON.parse(unb64(p)) as TokAluno;
  if (t.r !== resposta) throw new ErroPublico("token_invalido");
  return t;
}

export async function refDe(rodada: string, t: TokAluno): Promise<string> {
  return (await hmac(rodada, "ref:" + t.r + ":" + (t.b ? "b:" + t.b : "t:" + t.t + ":" + t.n))).slice(0, 24);
}

export function primeiroNome(n: string): string {
  return String(n || "").trim().split(/\s+/)[0] || "";
}

export async function corpo(req: Request): Promise<any> {
  const len = Number(req.headers.get("content-length") || 0);
  if (len > 2_000_000) throw new ErroPublico("payload_grande", 413);
  try { return await req.json(); } catch { throw new ErroPublico("json_invalido"); }
}

export function servir(fn: (req: Request) => Promise<Response>) {
  Deno.serve(async (req) => {
    if (req.method === "OPTIONS") return new Response("ok", { headers: cors(req) });
    if (req.method !== "POST") return json(req, { erro: "metodo" }, 405);
    try {
      return await fn(req);
    } catch (e) {
      const st = e instanceof ErroPublico ? e.status : 500;
      const msg = e instanceof ErroPublico ? e.message : "erro_interno";
      if (!(e instanceof ErroPublico)) console.error(e);
      return json(req, { erro: msg }, st);
    }
  });
}
