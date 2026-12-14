-- Pesquisa (Pedro, 14/12/2026): (1) quem indicou: aluno ou responsável; (2) respostas individuais no CRM.
-- Escopo: rede (schema). Anônimo continua anônimo: na lista individual sai sem nome, aluno, turma e professor.

-- (1) tipo de quem indicou
alter table public.pesq_indicacoes add column if not exists indicante_publico text
  check (indicante_publico in ('aluno','responsavel'));

create or replace function public.pesq_srv_sessao(p_id uuid, p_sessao_hash text) returns jsonb
language plpgsql security definer set search_path to 'public' as $function$
declare r pesq_respostas;
begin
  select * into r from pesq_respostas where id = p_id;
  if not found or r.sessao_hash <> p_sessao_hash then
    raise exception 'sessao_invalida' using errcode = 'P0001';
  end if;
  return jsonb_build_object('id', r.id, 'rodada_id', r.rodada_id, 'unidade', r.unidade, 'anonimo', r.anonimo,
    'nps', r.nps, 'status', r.status, 'respondente_nome', r.respondente_nome, 'publico', r.publico,
    'contato_wa', (select contato_wa from pesq_rodadas where id = r.rodada_id));
end $function$;

drop function if exists public.pesq_srv_indicar(uuid, uuid, text, text, jsonb);
create or replace function public.pesq_srv_indicar(p_rodada uuid, p_indicante_base uuid, p_indicante_nome text,
  p_indicante_wa text, p_indicados jsonb, p_indicante_publico text default null) returns jsonb
language plpgsql security definer set search_path to 'public' as $function$
declare v_un text; v_rod text; i jsonb; k text; kind text; lid uuid; pre boolean; dup boolean; n int := 0;
        v_pub text := case when p_indicante_publico in ('aluno','responsavel') then p_indicante_publico end;
begin
  select unidade, nome into v_un, v_rod from pesq_rodadas where id = p_rodada and ativa;
  if v_un is null then raise exception 'rodada_inativa' using errcode = 'P0001'; end if;
  kind := crm_wa_chave(p_indicante_wa);
  if kind is null then raise exception 'wa_invalido' using errcode = 'P0001'; end if;

  for i in select * from jsonb_array_elements(p_indicados) loop
    k := crm_wa_chave(i->>'whatsapp');
    continue when k is null or coalesce(trim(i->>'nome'), '') = '' or k = kind;
    continue when exists (select 1 from pesq_indicacoes where unidade = v_un and wa_chave = k and indicante_wa_chave = kind);
    dup := exists (select 1 from pesq_indicacoes where unidade = v_un and wa_chave = k);
    lid := null;
    select id into lid from crm_leads where unidade = v_un and wa_chave = k order by created_at limit 1;
    pre := lid is not null;
    if lid is null then
      insert into crm_leads (unidade, nome, whatsapp, origem, observacoes)
      values (v_un, trim(i->>'nome'), i->>'whatsapp', 'Indicação',
              'Indicado por ' || coalesce(nullif(trim(p_indicante_nome), ''), 'participante') ||
              case v_pub when 'aluno' then ' (aluno)' when 'responsavel' then ' (responsável)' else '' end ||
              ' na pesquisa de satisfação ' || v_rod || '.')
      returning id into lid;
    end if;
    insert into pesq_indicacoes (unidade, rodada_id, indicante_base_id, indicante_nome, indicante_wa,
                                 indicante_wa_chave, nome, whatsapp, wa_chave, lead_id, lead_preexistente, duplicada,
                                 indicante_publico)
    values (v_un, p_rodada, p_indicante_base, nullif(trim(p_indicante_nome), ''), p_indicante_wa, kind,
            trim(i->>'nome'), i->>'whatsapp', k, lid, pre and not dup, dup, v_pub);
    n := n + 1;
  end loop;
  return jsonb_build_object('ok', true, 'n', n);
end $function$;
revoke all on function public.pesq_srv_indicar(uuid, uuid, text, text, jsonb, text) from public, anon, authenticated;
grant execute on function public.pesq_srv_indicar(uuid, uuid, text, text, jsonb, text) to service_role;

-- carga: indicante identificado com uma única resposta de mesmo nome na rodada
update public.pesq_indicacoes i set indicante_publico = x.publico
  from (select i2.id, min(r.publico) publico, count(distinct r.publico) n
          from pesq_indicacoes i2 join pesq_respostas r
            on r.rodada_id = i2.rodada_id and r.unidade = i2.unidade and not r.anonimo
           and r.publico is not null and lower(trim(r.respondente_nome)) = lower(trim(i2.indicante_nome))
         where i2.indicante_publico is null group by i2.id) x
 where x.id = i.id and x.n = 1;

create or replace function public.pesq_crm_indicacoes(p_token uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $function$
declare v_un text;
begin
  perform crm_exige(p_token, 'indicacoes', 1);
  v_un := crm_sessao_unidade(p_token);
  return jsonb_build_object(
    'indicados', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'nome', i.nome, 'whatsapp', i.whatsapp,
        'indicante', i.indicante_nome, 'indicante_publico', i.indicante_publico, 'criado_em', i.criado_em, 'lead_id', i.lead_id,
        'etapa', l.etapa, 'consultor', l.responsavel, 'matricula_validada_em', l.matricula_validada_em,
        'lead_preexistente', i.lead_preexistente, 'duplicada', i.duplicada) order by i.criado_em desc), '[]'::jsonb)
      from pesq_indicacoes i left join crm_leads l on l.id = i.lead_id and l.unidade = i.unidade
     where i.unidade = v_un),
    'indicantes', (select coalesce(jsonb_agg(x order by x->>'nome'), '[]'::jsonb) from (
      select jsonb_build_object('chave', i.indicante_wa_chave, 'nome', max(i.indicante_nome), 'whatsapp', max(i.indicante_wa),
        'publico', max(i.indicante_publico),
        'indicacoes', count(*),
        'matriculas', (select count(*) from pesq_indicacao_descontos d where d.unidade = v_un and d.indicante_wa_chave = i.indicante_wa_chave),
        'no_ciclo', (select count(*) % 5 from pesq_indicacao_descontos d where d.unidade = v_un and d.indicante_wa_chave = i.indicante_wa_chave),
        'a_aplicar', (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'percentual', d.percentual, 'n_no_ciclo', d.n_no_ciclo,
                         'lead', l2.nome, 'criado_em', d.criado_em) order by d.criado_em), '[]'::jsonb)
                       from pesq_indicacao_descontos d left join crm_leads l2 on l2.id = d.lead_id
                      where d.unidade = v_un and d.indicante_wa_chave = i.indicante_wa_chave and d.aplicado_em is null),
        'percentual_proxima', least(100, (select coalesce(sum(d.percentual), 0) from pesq_indicacao_descontos d
                      where d.unidade = v_un and d.indicante_wa_chave = i.indicante_wa_chave and d.aplicado_em is null))) x
      from pesq_indicacoes i where i.unidade = v_un group by i.indicante_wa_chave) s));
end $function$;

-- (2) respostas individuais (módulo pesquisa >= ver). Anônimo: sem nome, aluno, turma, professor.
create or replace function public.pesq_crm_respostas(p_token uuid, p_rodada uuid default null, p_status text default null)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $function$
declare v_un text; v_rod pesq_rodadas;
begin
  perform crm_exige(p_token, 'pesquisa', 1);
  v_un := crm_sessao_unidade(p_token);
  select * into v_rod from pesq_rodadas
   where unidade = v_un and (id = p_rodada or (p_rodada is null and ativa)) order by criado_em desc limit 1;
  if v_rod.id is null then return jsonb_build_object('vazio', true, 'respostas', '[]'::jsonb); end if;
  return jsonb_build_object(
    'rodada', jsonb_build_object('id', v_rod.id, 'nome', v_rod.nome),
    'questionarios', (select jsonb_object_agg(q.publico, q.perguntas) from pesq_questionarios q where q.versao = v_rod.questionario_versao),
    'respostas', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', r.id, 'status', r.status, 'publico', r.publico, 'anonimo', r.anonimo,
        'nome', case when r.anonimo then null else r.respondente_nome end,
        'nps', r.nps, 'pede_retorno', r.pede_retorno, 'ultima_tela', r.ultima_tela,
        'iniciada_em', r.iniciada_em, 'concluida_em', r.concluida_em,
        'demanda_status', r.demanda_status, 'demanda_id', r.demanda_id,
        'pessoa', r.respostas,
        'alunos', (select coalesce(jsonb_agg(jsonb_build_object(
              'aluno', case when r.anonimo then null else b.aluno_nome end,
              'turma', case when r.anonimo then null else a.turma_codigo end,
              'professor', case when r.anonimo then null else a.professor end,
              'nivel', a.nivel, 'estagio', a.estagio, 'formato', a.formato, 'idioma', a.idioma,
              'respostas', a.respostas) order by b.aluno_nome), '[]'::jsonb)
            from pesq_avaliacoes a left join pesq_base b on b.id = a.base_id where a.resposta_id = r.id)
      ) order by coalesce(r.concluida_em, r.atualizada_em) desc), '[]'::jsonb)
      from pesq_respostas r
     where r.rodada_id = v_rod.id and r.unidade = v_un and (p_status is null or r.status = p_status)));
end $function$;
revoke all on function public.pesq_crm_respostas(uuid, uuid, text) from public;
grant execute on function public.pesq_crm_respostas(uuid, uuid, text) to anon, authenticated, service_role;

notify pgrst, 'reload schema';