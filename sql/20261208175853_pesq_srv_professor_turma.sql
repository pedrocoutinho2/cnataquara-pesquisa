-- Professor de uma turma da rodada (caminho "sem CPF": a pessoa escolhe a turma).
create or replace function public.pesq_srv_professor_turma(p_rodada uuid, p_turma text)
returns text language sql stable security definer set search_path = public as $$
  select professor from pesq_base where rodada_id = p_rodada and turma_codigo = p_turma
   group by professor order by count(*) desc limit 1
$$;
revoke all on function public.pesq_srv_professor_turma(uuid, text) from public, anon, authenticated;
grant execute on function public.pesq_srv_professor_turma(uuid, text) to service_role;
notify pgrst, 'reload schema';
