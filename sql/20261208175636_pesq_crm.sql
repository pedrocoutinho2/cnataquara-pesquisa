-- Pesquisa de satisfação · lado CRM (painel, demandas, telefones, indicações, descontos).
-- RPCs com token de sessão do CRM (crm_exige valida sessão, unidade e nível do módulo).
-- Unidade SEMPRE a da sessão (crm_sessao_unidade). Nenhum acesso direto às tabelas.

-- Módulos novos de permissão: pesquisa (painel e demandas), pesquisa_tel (telefones), indicacoes.
insert into public.crm_papel_permissoes (papel, modulo, nivel) values
  ('admin','pesquisa','total'), ('coordenacao','pesquisa','total'),
  ('secretaria','pesquisa','nenhum'), ('comercial','pesquisa','nenhum'), ('pedagogico','pesquisa','nenhum'),
  ('social_media','pesquisa','nenhum'), ('observador','pesquisa','nenhum'),
  ('admin','pesquisa_tel','total'), ('coordenacao','pesquisa_tel','total'), ('secretaria','pesquisa_tel','editar'),
  ('comercial','pesquisa_tel','nenhum'), ('pedagogico','pesquisa_tel','nenhum'),
  ('social_media','pesquisa_tel','nenhum'), ('observador','pesquisa_tel','nenhum'),
  ('admin','indicacoes','total'), ('coordenacao','indicacoes','total'), ('secretaria','indicacoes','editar'),
  ('comercial','indicacoes','editar'), ('pedagogico','indicacoes','nenhum'),
  ('social_media','indicacoes','nenhum'), ('observador','indicacoes','nenhum')
on conflict (papel, modulo) do nothing;

-- Soma n dias úteis (seg a sex) a uma data. Feriado não entra: prazo é sugestão editável.
create or replace function public.pesq_dias_uteis(p_de date, p_n int)
returns date language plpgsql immutable as $$
declare d date := p_de; k int := 0;
begin
  while k < p_n loop
    d := d + 1;
    if extract(isodow from d) < 6 then k := k + 1; end if;
  end loop;
  return d;
end $$;

-- ------------------------------------------------------------------ painel
create or replace function public.pesq_crm_painel(
  p_token uuid, p_rodada uuid default null, p_publico text default null,
  p_nivel text default null, p_professor text default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_un text; v_rod uuid; res jsonb;
begin
  perform crm_exige(p_token, 'pesquisa', 1);
  v_un := crm_sessao_unidade(p_token);
  v_rod := coalesce(p_rodada,
    (select id from pesq_rodadas where unidade = v_un order by ativa desc, criado_em desc limit 1));
  if v_rod is null or not exists (select 1 from pesq_rodadas where id = v_rod and unidade = v_un) then
    return jsonb_build_object('rodadas', '[]'::jsonb, 'vazio', true);
  end if;

  with
  av as (
    select a.* from pesq_avaliacoes a join pesq_respostas r on r.id = a.resposta_id
     where r.rodada_id = v_rod and r.unidade = v_un
       and (p_nivel is null or a.nivel = p_nivel)
       and (p_professor is null or a.professor = p_professor)),
  rs as (
    select r.* from pesq_respostas r
     where r.rodada_id = v_rod and r.unidade = v_un
       and (p_publico is null or r.publico = p_publico)
       and ((p_nivel is null and p_professor is null) or exists (select 1 from av where av.resposta_id = r.id))),
  avf as (select av.* from av join rs on rs.id = av.resposta_id),
  conc as (select * from rs where status = 'concluida'),
  esc_pessoa as (
    select k, round(avg((rs.respostas->>k)::numeric), 2) media, count(*) n
      from rs, unnest(array['estrutura','recepcao','material','portal','prof_online','comunicacao']) k
     where jsonb_typeof(rs.respostas->k) = 'number'
     group by k),
  esc_aluno as (
    select k, round(avg((avf.respostas->>k)::numeric), 2) media, count(*) n
      from avf, unnest(array['aulas','professor','evolucao']) k
     where jsonb_typeof(avf.respostas->k) = 'number'
     group by k),
  simnao as (
    select k, round(100.0 * avg(case when (avf.respostas->>k)::boolean then 1 else 0 end), 0) media, count(*) n
      from avf, unnest(array['fala_idioma','usa_fora']) k
     where jsonb_typeof(avf.respostas->k) = 'boolean'
     group by k)
  select jsonb_build_object(
    'rodada', (select jsonb_build_object('id', id, 'nome', nome, 'ativa', ativa, 'inicio', inicio, 'fim', fim) from pesq_rodadas where id = v_rod),
    'rodadas', (select jsonb_agg(jsonb_build_object('id', id, 'nome', nome, 'ativa', ativa) order by criado_em desc) from pesq_rodadas where unidade = v_un),
    'resumo', jsonb_build_object(
      'total', (select count(*) from rs),
      'concluidas', (select count(*) from conc),
      'parciais', (select count(*) from rs where status = 'parcial'),
      'anonimas', (select count(*) from conc where anonimo),
      'nao_conferidas', (select count(*) from conc where not conferida),
      'com_nps', (select count(*) from rs where nps is not null),
      'promotores', (select count(*) from rs where nps >= 9),
      'neutros', (select count(*) from rs where nps between 7 and 8),
      'detratores', (select count(*) from rs where nps <= 6),
      'nps', (select case when count(*) = 0 then null else round(100.0 * (count(*) filter (where nps >= 9) - count(*) filter (where nps <= 6)) / count(*)) end from rs where nps is not null),
      'alunos_base', (select count(*) from pesq_base where rodada_id = v_rod),
      'alunos_avaliados', (select count(distinct coalesce(base_id::text, ref)) from avf),
      'turmas_base', (select count(distinct turma_codigo) from pesq_base where rodada_id = v_rod and formato = 'presencial'),
      'turmas_com_resposta', (select count(distinct turma_codigo) from avf where formato = 'presencial')),
    'abandono', (select coalesce(jsonb_agg(jsonb_build_object('tela', t, 'n', n) order by n desc), '[]'::jsonb)
                   from (select coalesce(ultima_tela, '?') t, count(*) n from rs where status = 'parcial' group by 1) s),
    'perguntas', (select coalesce(jsonb_agg(jsonb_build_object('id', k, 'media', media, 'n', n, 'tipo', tipo)), '[]'::jsonb) from (
                    select k, media, n, 'escala' tipo from esc_aluno union all
                    select k, media, n, 'pct_sim' from simnao union all
                    select k, media, n, 'escala' from esc_pessoa) s),
    'prof_online_nunca', (select count(*) from rs where rs.respostas->>'prof_online' = 'nunca'),
    'professores', (select coalesce(jsonb_agg(p order by p->>'formato' desc, p->>'professor'), '[]'::jsonb) from (
       select jsonb_build_object('professor', professor, 'formato', formato, 'n', count(*),
         'turmas', count(distinct turma_codigo),
         'aulas', round(avg((respostas->>'aulas')::numeric) filter (where jsonb_typeof(respostas->'aulas') = 'number'), 2),
         'professor_nota', round(avg((respostas->>'professor')::numeric) filter (where jsonb_typeof(respostas->'professor') = 'number'), 2),
         'evolucao', round(avg((respostas->>'evolucao')::numeric) filter (where jsonb_typeof(respostas->'evolucao') = 'number'), 2),
         'fala_idioma_pct', round(100.0 * avg(case when (respostas->>'fala_idioma')::boolean then 1 else 0 end) filter (where jsonb_typeof(respostas->'fala_idioma') = 'boolean'))) p
       from avf where professor is not null group by professor, formato) s),
    'cursos', jsonb_build_object(
      'respostas', (select count(*) from rs where jsonb_typeof(respostas->'cursos_interesse') = 'array'),
      'interesse', (select coalesce(jsonb_object_agg(c, n), '{}'::jsonb) from (
          select c, count(*) n from rs, jsonb_array_elements_text(rs.respostas->'cursos_interesse') c
           where jsonb_typeof(rs.respostas->'cursos_interesse') = 'array' group by c) s),
      'para_quem', (select coalesce(jsonb_object_agg(c, n), '{}'::jsonb) from (
          select rs.respostas->>'cursos_para_quem' c, count(*) n from rs
           where rs.respostas ? 'cursos_para_quem' group by 1) s),
      'turnos', (select coalesce(jsonb_object_agg(c, n), '{}'::jsonb) from (
          select c, count(*) n from rs, jsonb_array_elements_text(rs.respostas->'cursos_turno') c
           where jsonb_typeof(rs.respostas->'cursos_turno') = 'array' group by c) s),
      'idades_robotica', (select coalesce(jsonb_object_agg(f, n), '{}'::jsonb) from (
          select case when i <= 6 then 'até 6' when i <= 9 then '7 a 9' when i <= 12 then '10 a 12'
                      when i <= 15 then '13 a 15' else '16+' end f, count(*) n
            from (select (rs.respostas->>'cursos_idade')::int i from rs
                   where jsonb_typeof(rs.respostas->'cursos_idade') = 'number'
                     and rs.respostas->'cursos_interesse' ? 'robotica') x group by 1) s)),
    'comentarios', (select coalesce(jsonb_agg(jsonb_build_object('texto', respostas->>'comentario', 'nps', nps,
                        'publico', publico, 'anonimo', anonimo, 'em', atualizada_em) order by atualizada_em desc), '[]'::jsonb)
                      from rs where coalesce(trim(respostas->>'comentario'), '') <> ''),
    'notas_baixas', (select coalesce(jsonb_agg(jsonb_build_object(
          'id', r.id, 'nome', r.respondente_nome, 'nps', r.nps, 'comentario', r.respostas->>'comentario',
          'pede_retorno', r.pede_retorno, 'contato_wa', r.contato_wa, 'publico', r.publico,
          'concluida_em', r.concluida_em,
          'alunos', (select coalesce(jsonb_agg(jsonb_build_object('nome', b.aluno_nome, 'turma', a.turma_codigo,
                       'professor', a.professor, 'aulas', a.respostas->'aulas', 'professor_nota', a.respostas->'professor')), '[]'::jsonb)
                       from pesq_avaliacoes a left join pesq_base b on b.id = a.base_id where a.resposta_id = r.id),
          'prioridade_sugerida', case when r.nps <= 3 then 'alta' else 'media' end,
          'prazo_sugerido', pesq_dias_uteis((now() at time zone 'America/Sao_Paulo')::date, case when r.nps <= 3 then 2 else 5 end)
        ) order by r.nps, r.concluida_em), '[]'::jsonb)
        from rs r where r.demanda_status = 'pendente'),
    'filtros', jsonb_build_object(
      'niveis', (select coalesce(jsonb_agg(distinct nivel), '[]'::jsonb) from pesq_base where rodada_id = v_rod),
      'professores', (select coalesce(jsonb_agg(distinct professor), '[]'::jsonb) from pesq_base where rodada_id = v_rod))
  ) into res;
  return res;
end $$;

-- Export CSV (uma linha por aluno avaliado; respostas da pessoa repetidas). Sem telefone.
create or replace function public.pesq_crm_export(p_token uuid, p_rodada uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_un text;
begin
  perform crm_exige(p_token, 'pesquisa', 1);
  v_un := crm_sessao_unidade(p_token);
  return (select coalesce(jsonb_agg(jsonb_build_object(
      'resposta', r.id, 'status', r.status, 'publico', r.publico, 'anonimo', r.anonimo, 'conferida', r.conferida,
      'respondente', r.respondente_nome, 'nps', r.nps, 'ultima_tela', r.ultima_tela,
      'iniciada_em', r.iniciada_em, 'concluida_em', r.concluida_em,
      'aluno', b.aluno_nome, 'turma', a.turma_codigo, 'nivel', a.nivel, 'estagio', a.estagio,
      'professor', a.professor, 'formato', a.formato,
      'pessoa', r.respostas, 'aluno_respostas', a.respostas) order by r.iniciada_em), '[]'::jsonb)
    from pesq_respostas r
    left join pesq_avaliacoes a on a.resposta_id = r.id
    left join pesq_base b on b.id = a.base_id
   where r.rodada_id = p_rodada and r.unidade = v_un);
end $$;

-- ---------------------------------------------------------- demandas (modo sugestão)
create or replace function public.pesq_crm_demanda_criar(
  p_token uuid, p_resposta uuid, p_titulo text, p_descricao text, p_prioridade text,
  p_prazo date, p_responsaveis text[])
returns uuid language plpgsql security definer set search_path = public as $$
declare u crm_usuarios; v_un text; r pesq_respostas; did uuid;
begin
  u := crm_exige(p_token, 'pesquisa', 2);
  v_un := crm_sessao_unidade(p_token);
  select * into r from pesq_respostas where id = p_resposta and unidade = v_un for update;
  if not found then raise exception 'nao_encontrado' using errcode = 'P0001'; end if;
  if r.demanda_status = 'criada' then return r.demanda_id; end if;
  if coalesce(trim(p_titulo), '') = '' then raise exception 'titulo_obrigatorio' using errcode = 'P0001'; end if;
  insert into crm_demandas (titulo, descricao, prioridade, prazo, status, origem, criado_por, responsaveis, unidade)
  values (trim(p_titulo), p_descricao, coalesce(p_prioridade, 'media'), p_prazo, 'pendente', 'pesquisa',
          u.nome, coalesce(p_responsaveis, '{}'), v_un)
  returning id into did;
  update pesq_respostas set demanda_status = 'criada', demanda_id = did where id = r.id;
  return did;
end $$;

create or replace function public.pesq_crm_demanda_descartar(p_token uuid, p_resposta uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_un text;
begin
  perform crm_exige(p_token, 'pesquisa', 2);
  v_un := crm_sessao_unidade(p_token);
  update pesq_respostas set demanda_status = 'descartada'
   where id = p_resposta and unidade = v_un and demanda_status = 'pendente';
end $$;

-- ------------------------------------------------------------------ telefones
create or replace function public.pesq_crm_telefones(p_token uuid, p_pendentes boolean default true)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_un text;
begin
  perform crm_exige(p_token, 'pesquisa_tel', 1);
  v_un := crm_sessao_unidade(p_token);
  return (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'aluno', b.aluno_nome,
             'responsavel', b.responsavel_nome, 'turma', b.turma_codigo, 'wa_novo', t.wa_novo,
             'pedido_em', t.pedido_em, 'atualizado_em', t.atualizado_em, 'atualizado_por', t.atualizado_por)
             order by t.pedido_em), '[]'::jsonb)
            from pesq_telefones t join pesq_base b on b.id = t.base_id
           where t.unidade = v_un and (not p_pendentes or t.atualizado_em is null));
end $$;

create or replace function public.pesq_crm_telefone_feito(p_token uuid, p_id uuid, p_feito boolean default true)
returns void language plpgsql security definer set search_path = public as $$
declare u crm_usuarios; v_un text;
begin
  u := crm_exige(p_token, 'pesquisa_tel', 2);
  v_un := crm_sessao_unidade(p_token);
  update pesq_telefones set atualizado_em = case when p_feito then now() end,
                            atualizado_por = case when p_feito then u.nome end
   where id = p_id and unidade = v_un;
end $$;

-- ---------------------------------------------------------- indicações e descontos
-- Matrícula do indicado validada (CNA Race) → desconto candidato: 10% da 1ª à 4ª,
-- 100% na 5ª (no lugar dos 10%), e o ciclo recomeça. Aplicação é manual no Box.
create or replace function public.pesq_indicacao_desconto_tg()
returns trigger language plpgsql security definer set search_path = public as $$
declare i pesq_indicacoes; qtd int; n int;
begin
  if new.matricula_validada_em is null or old.matricula_validada_em is not null then return new; end if;
  select * into i from pesq_indicacoes
   where lead_id = new.id and unidade = new.unidade and not duplicada and not lead_preexistente
   order by criado_em limit 1;
  if not found then return new; end if;
  if exists (select 1 from pesq_indicacao_descontos where lead_id = new.id) then return new; end if;
  select count(*) into qtd from pesq_indicacao_descontos
   where unidade = new.unidade and indicante_wa_chave = i.indicante_wa_chave;
  n := (qtd % 5) + 1;
  insert into pesq_indicacao_descontos (unidade, indicante_wa_chave, indicante_nome, indicacao_id, lead_id, n_no_ciclo, percentual)
  values (new.unidade, i.indicante_wa_chave, i.indicante_nome, i.id, new.id, n, case when n = 5 then 100 else 10 end);
  return new;
end $$;

drop trigger if exists z_pesq_indicacao_desconto_tg on public.crm_leads;
create trigger z_pesq_indicacao_desconto_tg after update of matricula_validada_em on public.crm_leads
  for each row execute function public.pesq_indicacao_desconto_tg();

create or replace function public.pesq_crm_indicacoes(p_token uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_un text;
begin
  perform crm_exige(p_token, 'indicacoes', 1);
  v_un := crm_sessao_unidade(p_token);
  return jsonb_build_object(
    'indicados', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'nome', i.nome, 'whatsapp', i.whatsapp,
        'indicante', i.indicante_nome, 'criado_em', i.criado_em, 'lead_id', i.lead_id,
        'etapa', l.etapa, 'consultor', l.responsavel, 'matricula_validada_em', l.matricula_validada_em,
        'lead_preexistente', i.lead_preexistente, 'duplicada', i.duplicada) order by i.criado_em desc), '[]'::jsonb)
      from pesq_indicacoes i left join crm_leads l on l.id = i.lead_id and l.unidade = i.unidade
     where i.unidade = v_un),
    'indicantes', (select coalesce(jsonb_agg(x order by x->>'nome'), '[]'::jsonb) from (
      select jsonb_build_object('chave', i.indicante_wa_chave, 'nome', max(i.indicante_nome), 'whatsapp', max(i.indicante_wa),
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
end $$;

create or replace function public.pesq_crm_desconto_aplicado(p_token uuid, p_ids uuid[])
returns int language plpgsql security definer set search_path = public as $$
declare u crm_usuarios; v_un text; n int;
begin
  u := crm_exige(p_token, 'indicacoes', 2);
  v_un := crm_sessao_unidade(p_token);
  update pesq_indicacao_descontos set aplicado_em = now(), aplicado_por = u.nome
   where id = any(p_ids) and unidade = v_un and aplicado_em is null;
  get diagnostics n = row_count;
  return n;
end $$;

-- pesq_crm_* : anon chama (o token é a autorização); helper interno fica fechado.
do $$
declare f record;
begin
  for f in select p.oid::regprocedure sig, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and (p.proname like 'pesq\_crm\_%' or p.proname in ('pesq_indicacao_desconto_tg','pesq_dias_uteis')) loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.proname like 'pesq\_crm\_%' then
      execute format('grant execute on function %s to anon, authenticated', f.sig);
    end if;
  end loop;
end $$;

notify pgrst, 'reload schema';
