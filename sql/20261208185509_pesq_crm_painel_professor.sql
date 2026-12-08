-- Painel: NPS e detalhe por professor, avaliações, detratores anônimos; professor com menos de 3 avaliações fica oculto.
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
      'avaliacoes', (select count(*) from avf),
      'detratores_anonimos', (select count(*) from rs where nps <= 6 and anonimo),
      'turmas_base', (select count(distinct turma_codigo) from pesq_base where rodada_id = v_rod and formato = 'presencial'),
      'turmas_com_resposta', (select count(distinct turma_codigo) from avf where formato = 'presencial')),
    'abandono', (select coalesce(jsonb_agg(jsonb_build_object('tela', t, 'n', n) order by n desc), '[]'::jsonb)
                   from (select coalesce(ultima_tela, '?') t, count(*) n from rs where status = 'parcial' group by 1) s),
    'perguntas', (select coalesce(jsonb_agg(jsonb_build_object('id', k, 'media', media, 'n', n, 'tipo', tipo)), '[]'::jsonb) from (
                    select k, media, n, 'escala' tipo from esc_aluno union all
                    select k, media, n, 'pct_sim' from simnao union all
                    select k, media, n, 'escala' from esc_pessoa) s),
    'prof_online_nunca', (select count(*) from rs where rs.respostas->>'prof_online' = 'nunca'),
    -- Professor com menos de 3 avaliações aparece sem notas nem comentários (anonimato, sobretudo no Conecta).
    'professores', (select coalesce(jsonb_agg(p order by p->>'formato' desc, p->>'professor'), '[]'::jsonb) from (
       select case when count(*) < 3 then jsonb_build_object('professor', professor, 'formato', formato, 'n', count(*),
                'turmas', count(distinct turma_codigo), 'oculto', true)
         else jsonb_build_object('professor', professor, 'formato', formato, 'n', count(*), 'oculto', false,
         'turmas', count(distinct turma_codigo),
         'nps', (select round(100.0 * (count(*) filter (where r2.nps >= 9) - count(*) filter (where r2.nps <= 6)) / nullif(count(*), 0))
                   from rs r2 where r2.nps is not null and r2.id in (select a2.resposta_id from avf a2 where a2.professor = avf.professor and a2.formato = avf.formato)),
         'aulas', round(avg((respostas->>'aulas')::numeric) filter (where jsonb_typeof(respostas->'aulas') = 'number'), 2),
         'professor_nota', round(avg((respostas->>'professor')::numeric) filter (where jsonb_typeof(respostas->'professor') = 'number'), 2),
         'evolucao', round(avg((respostas->>'evolucao')::numeric) filter (where jsonb_typeof(respostas->'evolucao') = 'number'), 2),
         'fala_idioma_pct', round(100.0 * avg(case when (respostas->>'fala_idioma')::boolean then 1 else 0 end) filter (where jsonb_typeof(respostas->'fala_idioma') = 'boolean')),
         'detalhe_turmas', (select coalesce(jsonb_agg(t order by t->>'turma'), '[]'::jsonb) from (
             select jsonb_build_object('turma', a3.turma_codigo, 'estagio', min(a3.estagio), 'n', count(*),
               'aulas', round(avg((a3.respostas->>'aulas')::numeric) filter (where jsonb_typeof(a3.respostas->'aulas') = 'number'), 2),
               'professor_nota', round(avg((a3.respostas->>'professor')::numeric) filter (where jsonb_typeof(a3.respostas->'professor') = 'number'), 2)) t
             from avf a3 where a3.professor = avf.professor and a3.formato = avf.formato group by a3.turma_codigo having count(*) >= 3) s),
         'comentarios', (select coalesce(jsonb_agg(jsonb_build_object('texto', r3.respostas->>'comentario', 'nps', r3.nps)), '[]'::jsonb)
             from rs r3 where coalesce(trim(r3.respostas->>'comentario'), '') <> ''
              and r3.id in (select a4.resposta_id from avf a4 where a4.professor = avf.professor and a4.formato = avf.formato)))
         end p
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

notify pgrst, 'reload schema';
