-- Observações opcionais de cada tela do formulário, para o painel do CRM.
-- Anônimo sai sem turma; professor só aparece quando tem 3 ou mais avaliações na rodada.
create or replace function public.pesq_crm_observacoes(p_token uuid, p_rodada uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_un text; v_rod uuid;
begin
  perform crm_exige(p_token, 'pesquisa', 1);
  v_un := crm_sessao_unidade(p_token);
  v_rod := coalesce(p_rodada, (select id from pesq_rodadas where unidade = v_un order by ativa desc, criado_em desc limit 1));
  if not exists (select 1 from pesq_rodadas where id = v_rod and unidade = v_un) then return '[]'::jsonb; end if;
  return (select coalesce(jsonb_agg(o order by o->>'em' desc), '[]'::jsonb) from (
    select jsonb_build_object('parte', case k when 'obs_escola' then 'A escola e o material' when 'obs_portal' then 'Portal, professor online e comunicação' else 'Novos cursos' end,
             'texto', r.respostas->>k, 'nps', r.nps, 'anonimo', r.anonimo, 'publico', r.publico,
             'nome', r.respondente_nome, 'turma', null, 'professor', null, 'em', r.atualizada_em) o
      from pesq_respostas r, unnest(array['obs_escola','obs_portal','obs_cursos']) k
     where r.rodada_id = v_rod and r.unidade = v_un and coalesce(trim(r.respostas->>k), '') <> ''
    union all
    select jsonb_build_object('parte', case k when 'obs_p1' then 'A aula e o professor' else 'O aprendizado' end,
             'texto', a.respostas->>k, 'nps', r.nps, 'anonimo', r.anonimo, 'publico', r.publico,
             'nome', r.respondente_nome, 'turma', case when r.anonimo then null else a.turma_codigo end,
             'professor', case when (select count(*) from pesq_avaliacoes a2 join pesq_respostas r2 on r2.id = a2.resposta_id
                                      where r2.rodada_id = v_rod and a2.professor = a.professor and a2.formato = a.formato) >= 3
                               then a.professor end,
             'em', a.atualizada_em)
      from pesq_avaliacoes a join pesq_respostas r on r.id = a.resposta_id, unnest(array['obs_p1','obs_p2']) k
     where r.rodada_id = v_rod and r.unidade = v_un and coalesce(trim(a.respostas->>k), '') <> ''
  ) s);
end $$;
revoke all on function public.pesq_crm_observacoes(uuid, uuid) from public;
grant execute on function public.pesq_crm_observacoes(uuid, uuid) to anon, authenticated;
notify pgrst, 'reload schema';
