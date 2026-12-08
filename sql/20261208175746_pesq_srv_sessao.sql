-- Valida o segredo de sessão da resposta e devolve o mínimo para as Edge Functions.
create or replace function public.pesq_srv_sessao(p_id uuid, p_sessao_hash text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r pesq_respostas;
begin
  select * into r from pesq_respostas where id = p_id;
  if not found or r.sessao_hash <> p_sessao_hash then
    raise exception 'sessao_invalida' using errcode = 'P0001';
  end if;
  return jsonb_build_object('id', r.id, 'rodada_id', r.rodada_id, 'unidade', r.unidade, 'anonimo', r.anonimo,
    'nps', r.nps, 'status', r.status, 'respondente_nome', r.respondente_nome,
    'contato_wa', (select contato_wa from pesq_rodadas where id = r.rodada_id));
end $$;
revoke all on function public.pesq_srv_sessao(uuid, text) from public, anon, authenticated;
grant execute on function public.pesq_srv_sessao(uuid, text) to service_role;
notify pgrst, 'reload schema';
