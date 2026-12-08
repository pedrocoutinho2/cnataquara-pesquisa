// pesq-resposta-salvar · salvamento a cada "Continuar".
// {resposta_id, sessao, tela, alunos?:[token] (tela confirma), avaliacoes?:[{token, respostas}],
//  pessoa?:{...}, nps?, concluir?, pede_retorno?, wa?}
import { corpo, ErroPublico, json, refDe, rpc, servir, sha256, tokenLer, waChave } from "../_pesq/comum.ts";

const ESC = (v: unknown) => Number.isInteger(v) && (v as number) >= 1 && (v as number) <= 5;
const TXT = (v: unknown, n: number) => typeof v === "string" ? v.trim().slice(0, n) : undefined;
const SUBSET = (v: unknown, ok: string[]) => Array.isArray(v) && v.length <= ok.length && v.every((x) => ok.includes(x));

function limpaAluno(r: any): Record<string, unknown> {
  const o: Record<string, unknown> = {};
  if (!r || typeof r !== "object") return o;
  for (const k of ["aulas", "professor", "evolucao"]) if (ESC(r[k])) o[k] = r[k];
  for (const k of ["fala_idioma", "usa_fora"]) if (typeof r[k] === "boolean") o[k] = r[k];
  if (r.usa_fora === true && TXT(r.usa_fora_texto, 300)) o.usa_fora_texto = TXT(r.usa_fora_texto, 300);
  for (const k of ["obs_p1", "obs_p2"]) if (typeof r[k] === "string") o[k] = TXT(r[k], 1000);
  return o;
}

function limpaPessoa(r: any): Record<string, unknown> {
  const o: Record<string, unknown> = {};
  if (!r || typeof r !== "object") return o;
  for (const k of ["estrutura", "recepcao", "material", "portal", "comunicacao"]) if (ESC(r[k])) o[k] = r[k];
  if (ESC(r.prof_online) || r.prof_online === "nunca") o.prof_online = r.prof_online;
  if (typeof r.comentario === "string") o.comentario = TXT(r.comentario, 2000);
  for (const k of ["obs_escola", "obs_portal", "obs_cursos"]) if (typeof r[k] === "string") o[k] = TXT(r[k], 1000);
  if (SUBSET(r.cursos_interesse, ["robotica", "coreano", "soft_skills", "nenhum"])) o.cursos_interesse = r.cursos_interesse;
  if (["mim", "filho", "ambos"].includes(r.cursos_para_quem)) o.cursos_para_quem = r.cursos_para_quem;
  if (Number.isInteger(r.cursos_idade) && r.cursos_idade >= 1 && r.cursos_idade <= 99) o.cursos_idade = r.cursos_idade;
  if (SUBSET(r.cursos_turno, ["manha", "tarde", "noite", "sabado"])) o.cursos_turno = r.cursos_turno;
  return o;
}

const TELAS = /^(main|confirma|naoachou|turma|aula-\d{1,2}-[12]|escola|portal|nps|cursos|indica|fim)$/;

servir(async (req) => {
  const b = await corpo(req);
  const sh = await sha256(String(b.sessao || ""));
  const s = await rpc<any>("pesq_srv_sessao", { p_id: b.resposta_id, p_sessao_hash: sh });
  const tela = String(b.tela || "");
  if (!TELAS.test(tela)) throw new ErroPublico("tela_invalida");

  let avaliacoes: any[] | null = null;
  let publico: string | null = null, conferida: boolean | null = null, respondente: string | null = null;

  const entrada: { token: string; respostas?: any }[] =
    Array.isArray(b.alunos) ? b.alunos.map((t: string) => ({ token: t })) :
    Array.isArray(b.avaliacoes) ? b.avaliacoes : [];
  if (entrada.length > 10) throw new ErroPublico("muitos_alunos");

  if (entrada.length) {
    avaliacoes = [];
    let algumOutro = false, todosConferidos = true;
    for (const e of entrada) {
      const t = await tokenLer(s.rodada_id, s.id, e.token);
      const item: any = { ref: await refDe(s.rodada_id, t), respostas: limpaAluno(e.respostas) };
      if (t.b) {
        const base = await rpc<any>("pesq_srv_base_um", { p_rodada: s.rodada_id, p_base: t.b });
        if (!base) throw new ErroPublico("aluno_invalido");
        Object.assign(item, {
          base_id: base.id, turma_codigo: base.turma_codigo, nivel: base.nivel, estagio: base.estagio,
          professor: base.professor, formato: base.formato, idioma: base.idioma, conferida: true,
        });
        if (!t.p) { algumOutro = true; respondente ??= base.responsavel_nome; }
        else respondente ??= base.aluno_nome;
      } else if (t.t) {
        const turmas = await rpc<any[]>("pesq_srv_turmas", { p_rodada: s.rodada_id });
        const tm = turmas.find((x) => x.turma_codigo === t.t);
        if (!tm) throw new ErroPublico("turma_invalida");
        // Professor da turma vem da base (mesma turma, mesmo professor).
        const prof = await rpc<string>("pesq_srv_professor_turma", { p_rodada: s.rodada_id, p_turma: t.t });
        Object.assign(item, {
          base_id: null, turma_codigo: t.t, nivel: tm.nivel, estagio: tm.estagio, professor: prof,
          formato: tm.formato, idioma: tm.idioma, conferida: false,
        });
        todosConferidos = false;
        if (typeof e.respostas?.publico === "string") algumOutro = e.respostas.publico === "responsavel";
      }
      avaliacoes.push(item);
    }
    if (tela === "confirma" || tela === "turma") {
      publico = algumOutro ? "responsavel" : "aluno";
      if (b.publico === "responsavel" || b.publico === "aluno") publico = b.publico;
      conferida = todosConferidos;
    }
  }

  const nps = Number.isInteger(b.nps) && b.nps >= 0 && b.nps <= 10 ? b.nps : null;
  const k = waChave(b.wa);
  const r = await rpc<any>("pesq_srv_resposta_salvar", {
    p_id: s.id, p_sessao_hash: sh, p_tela: tela, p_publico: publico, p_conferida: conferida,
    p_respostas: limpaPessoa(b.pessoa), p_nps: nps, p_avaliacoes: avaliacoes,
    p_concluir: !!b.concluir, p_pede_retorno: typeof b.pede_retorno === "boolean" ? b.pede_retorno : null,
    p_contato_wa: k ? String(b.wa).slice(0, 30) : null, p_respondente: respondente,
  });
  return json(req, { ok: true, status: r.status, contato_unidade: b.concluir ? s.contato_wa : undefined });
});
