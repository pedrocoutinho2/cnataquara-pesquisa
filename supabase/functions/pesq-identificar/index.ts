// pesq-identificar · formulário público. Ações:
//   wa     {unidade, wa, anonimo}              → abre/reabre a resposta e procura alunos pelo WhatsApp
//   cpf    {resposta_id, sessao, cpf, atualizar_wa?, wa?} → procura pelo CPF (fallback e "adicionar aluno")
//   turmas {resposta_id, sessao}               → turmas da rodada para quem não tem CPF
// Devolve só primeiro nome e turma. Nunca telefone, CPF ou nome do responsável.
import {
  aleatorio, chaveResposta, corpo, cpfLimpo, ErroPublico, hashCpf, hashWa, ipHash, json,
  primeiroNome, rpc, servir, sha256, tokenAssinar, waChave,
} from "../_pesq/comum.ts";

const LIM_WA = 30;   // por IP por hora
const LIM_CPF = 12;

async function alunosParaFront(rodada: string, resposta: string, achados: any[]) {
  const out = [];
  for (const a of achados) {
    const proprio = !a.menor && (a.tipos || []).some((t: string) => t === "wa_aluno" || t === "cpf_aluno");
    out.push({
      token: await tokenAssinar(rodada, { r: resposta, b: a.base_id, p: proprio ? 1 : 0 }),
      nome: primeiroNome(a.aluno_nome),
      estagio: a.estagio || a.nivel || "",
      turma: a.turma_codigo,
      idioma: a.idioma || "Inglês",
      formato: a.formato,
      proprio,
    });
  }
  return out;
}

servir(async (req) => {
  const b = await corpo(req);
  const ip = await ipHash(req);

  if (b.acao === "wa") {
    const unidade = String(b.unidade || "taquara");
    if (!/^[a-z-]{3,30}$/.test(unidade)) throw new ErroPublico("unidade_invalida");
    if (!(await rpc<boolean>("pesq_srv_limite", { p_ip_hash: ip, p_tipo: "wa", p_max: LIM_WA }))) {
      throw new ErroPublico("muitas_tentativas", 429);
    }
    const k = waChave(b.wa);
    if (!k) throw new ErroPublico("wa_invalido");
    const rod = await rpc<any>("pesq_srv_rodada_ativa", { p_unidade: unidade });
    if (!rod) throw new ErroPublico("sem_rodada", 404);
    const sessao = aleatorio();
    const ab = await rpc<any>("pesq_srv_resposta_abrir", {
      p_rodada: rod.id, p_chave: await chaveResposta(rod.id, k), p_sessao_hash: await sha256(sessao),
      p_anonimo: !!b.anonimo, p_tela: "main",
    });
    const achados = await rpc<any[]>("pesq_srv_buscar", { p_rodada: rod.id, p_hashes: [await hashWa(rod.id, k)] });
    return json(req, {
      resposta_id: ab.id, sessao, retomada: !ab.novo, status: ab.status,
      rodada: rod.nome, alunos: await alunosParaFront(rod.id, ab.id, achados),
    });
  }

  // As demais ações exigem a sessão da resposta.
  const s = await rpc<any>("pesq_srv_sessao", { p_id: b.resposta_id, p_sessao_hash: await sha256(String(b.sessao || "")) });

  if (b.acao === "cpf") {
    if (!(await rpc<boolean>("pesq_srv_limite", { p_ip_hash: ip, p_tipo: "cpf", p_max: LIM_CPF }))) {
      throw new ErroPublico("muitas_tentativas", 429);
    }
    const cpf = cpfLimpo(b.cpf);
    if (!cpf) throw new ErroPublico("cpf_invalido");
    const achados = await rpc<any[]>("pesq_srv_buscar", { p_rodada: s.rodada_id, p_hashes: [await hashCpf(s.rodada_id, cpf)] });
    let telefone = false;
    if (achados.length && b.atualizar_wa) {
      const k = waChave(b.wa);
      if (k) {
        await rpc("pesq_srv_telefone", { p_rodada: s.rodada_id, p_base_ids: achados.map((a) => a.base_id), p_wa_novo: String(b.wa).slice(0, 30) });
        telefone = true;
      }
    }
    return json(req, { alunos: await alunosParaFront(s.rodada_id, s.id, achados), telefone });
  }

  if (b.acao === "turmas") {
    const turmas = await rpc<any[]>("pesq_srv_turmas", { p_rodada: s.rodada_id });
    const out = [];
    for (const t of turmas) {
      out.push({
        token: await tokenAssinar(s.rodada_id, { r: s.id, t: t.turma_codigo, n: aleatorio(4) }),
        nivel: t.nivel, estagio: t.estagio, periodo: t.periodo, idioma: t.idioma,
      });
    }
    return json(req, { turmas: out });
  }

  throw new ErroPublico("acao_invalida");
});
