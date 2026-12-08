drop function if exists public.pesq_srv_base_importar(uuid, jsonb);
-- Importação da base. p_acrescentar = false substitui a base da rodada; true só acrescenta linhas.
create or replace function public.pesq_srv_base_importar(p_rodada uuid, p_linhas jsonb, p_acrescentar boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_un text; l jsonb; bid uuid; c jsonb; n int := 0; nc int := 0;
begin
  select unidade into v_un from pesq_rodadas where id = p_rodada;
  if v_un is null then raise exception 'rodada_inexistente' using errcode = 'P0001'; end if;
  if not p_acrescentar then
    if exists (select 1 from pesq_avaliacoes a join pesq_respostas r on r.id = a.resposta_id
                where r.rodada_id = p_rodada and a.base_id is not null) then
      raise exception 'rodada_com_respostas' using errcode = 'P0001';
    end if;
    delete from pesq_base where rodada_id = p_rodada;
  end if;
  for l in select * from jsonb_array_elements(p_linhas) loop
    insert into pesq_base (rodada_id, unidade, aluno_nome, responsavel_nome, turma_codigo, periodo,
                           segmento, nivel, estagio, professor, formato, idioma, menor, idade)
    values (p_rodada, v_un, l->>'aluno_nome', l->>'responsavel_nome', l->>'turma_codigo', l->>'periodo',
            l->>'segmento', l->>'nivel', l->>'estagio', l->>'professor', l->>'formato', l->>'idioma',
            (l->>'menor')::boolean, (l->>'idade')::smallint)
    returning id into bid;
    n := n + 1;
    for c in select * from jsonb_array_elements(coalesce(l->'chaves', '[]'::jsonb)) loop
      insert into pesq_base_chaves (base_id, rodada_id, unidade, tipo, hash)
      values (bid, p_rodada, v_un, c->>'tipo', c->>'hash') on conflict do nothing;
      nc := nc + 1;
    end loop;
  end loop;
  return jsonb_build_object('alunos', n, 'chaves', nc);
end $$;

revoke all on function public.pesq_srv_base_importar(uuid, jsonb, boolean) from public, anon, authenticated;
grant execute on function public.pesq_srv_base_importar(uuid, jsonb, boolean) to service_role;
notify pgrst, 'reload schema';
