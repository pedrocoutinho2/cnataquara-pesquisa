// pesq-base-importar · importa a base da rodada (só admin).
// Autorização: header x-pesq-ticket (ticket de uso único criado por admin no banco)
//              ou x-crm-token (sessão do CRM com nível total no módulo pesquisa).
// Corpo: {rodada_id, acrescentar?: true (não apaga a base atual), linhas:[{aluno_nome, responsavel_nome, turma_codigo, periodo, segmento, nivel,
//         estagio, professor, formato, idioma, idade, wa:{aluno,resp_pedag,resp_fin}, cpf:{aluno,resp_pedag,resp_fin}}]}
// Telefone e CPF chegam em claro pela conexão, viram HMAC aqui e são descartados. Nunca vão para o banco.
import { corpo, cpfLimpo, db, ErroPublico, hashCpf, hashWa, json, rpc, servir, sha256, waChave } from "../_pesq/comum.ts";

servir(async (req) => {
  const b = await corpo(req);
  const rodada = String(b.rodada_id || "");
  const ticket = req.headers.get("x-pesq-ticket");
  const tokCrm = req.headers.get("x-crm-token");
  if (ticket) {
    const r = await rpc<string | null>("pesq_srv_ticket_usar", { p_ticket_hash: await sha256(ticket) });
    if (!r || r !== rodada) throw new ErroPublico("ticket_invalido", 401);
  } else if (tokCrm) {
    const { error } = await db().rpc("crm_exige", { p_token: tokCrm, p_mod: "pesquisa", p_min: 3 });
    if (error) throw new ErroPublico("sem_permissao", 403);
  } else throw new ErroPublico("sem_autorizacao", 401);

  const linhas = Array.isArray(b.linhas) ? b.linhas : [];
  if (!linhas.length || linhas.length > 5000) throw new ErroPublico("linhas_invalidas");
  const T = (v: unknown, n = 200) => (v == null ? null : String(v).trim().slice(0, n) || null);
  const out = [];
  for (const l of linhas) {
    const chaves: { tipo: string; hash: string }[] = [];
    for (const [campo, tipo] of [["aluno", "aluno"], ["resp_pedag", "resp_pedag"], ["resp_fin", "resp_fin"]]) {
      const k = waChave(l.wa?.[campo]);
      if (k) chaves.push({ tipo: "wa_" + tipo, hash: await hashWa(rodada, k) });
      const c = cpfLimpo(l.cpf?.[campo]);
      if (c) chaves.push({ tipo: "cpf_" + tipo, hash: await hashCpf(rodada, c) });
    }
    const idade = Number.isInteger(l.idade) ? l.idade : null;
    if (!T(l.aluno_nome) || !T(l.turma_codigo) || !["presencial", "conecta"].includes(l.formato)) {
      throw new ErroPublico("linha_invalida");
    }
    out.push({
      aluno_nome: T(l.aluno_nome), responsavel_nome: T(l.responsavel_nome), turma_codigo: T(l.turma_codigo, 40),
      periodo: T(l.periodo, 60), segmento: T(l.segmento, 60), nivel: T(l.nivel, 60), estagio: T(l.estagio, 80),
      professor: T(l.professor), formato: l.formato, idioma: T(l.idioma, 30),
      menor: idade == null ? true : idade < 18, idade, chaves,
    });
  }
  const r = await rpc<any>("pesq_srv_base_importar", { p_rodada: rodada, p_linhas: out, p_acrescentar: b.acrescentar === true });
  return json(req, { ok: true, ...r });
});
