// pesq-indicacao-criar · indicações de quem deu nota 8 a 10.
// {resposta_id, sessao, wa, nome?, aluno_token?, indicados:[{nome, whatsapp}] (até 5)}
// A sessão só autoriza; a indicação NÃO guarda ligação com a resposta (anônimo continua anônimo).
// v3 (14/12/2026): grava se quem indica é aluno ou responsável (publico da resposta), pedido do Pedro.
import { corpo, ErroPublico, ipHash, json, rpc, servir, sha256, tokenLer, waChave } from "../_pesq/comum.ts";

servir(async (req) => {
  const b = await corpo(req);
  const s = await rpc<any>("pesq_srv_sessao", { p_id: b.resposta_id, p_sessao_hash: await sha256(String(b.sessao || "")) });
  if (s.nps == null || s.nps < 8) throw new ErroPublico("indicacao_so_promotor", 403);
  if (!(await rpc<boolean>("pesq_srv_limite", { p_ip_hash: await ipHash(req), p_tipo: "ind", p_max: 10 }))) {
    throw new ErroPublico("muitas_tentativas", 429);
  }
  if (!waChave(b.wa)) throw new ErroPublico("wa_invalido");
  const lista = (Array.isArray(b.indicados) ? b.indicados : []).slice(0, 5)
    .map((i: any) => ({ nome: String(i?.nome || "").trim().slice(0, 120), whatsapp: String(i?.whatsapp || "").slice(0, 30) }))
    .filter((i: any) => i.nome && waChave(i.whatsapp));
  if (!lista.length) return json(req, { ok: true, n: 0 });

  let base: string | null = null;
  if (!s.anonimo && b.aluno_token) {
    const t = await tokenLer(s.rodada_id, s.id, b.aluno_token);
    base = t.b || null;
  }
  const nome = s.anonimo ? String(b.nome || "").trim().slice(0, 120) : (s.respondente_nome || String(b.nome || "").trim());
  if (!nome) throw new ErroPublico("nome_obrigatorio");

  const r = await rpc<any>("pesq_srv_indicar", {
    p_rodada: s.rodada_id, p_indicante_base: base, p_indicante_nome: nome,
    p_indicante_wa: String(b.wa).slice(0, 30), p_indicados: lista,
    p_indicante_publico: s.publico === "aluno" || s.publico === "responsavel" ? s.publico : null,
  });
  return json(req, { ok: true, n: r.n });
});
