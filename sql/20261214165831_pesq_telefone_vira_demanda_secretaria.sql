-- Pesquisa: cada telefone novo pedido na pesquisa vira demanda da SECRETARIA (Pedro, 14/12/2026).
-- Escopo: rede (schema). Dado: só onde houver pesq_telefones (hoje taquara).
-- O número NÃO vai para a demanda: crm_demandas ainda tem anon_all (dívida nº 1); o número fica em
-- pesq_telefones (RLS fechada), visto em Operação › Telefones do Box.
-- Baixa em qualquer lado fecha o outro: concluir a demanda marca "Atualizado no Box" e vice-versa.
alter table public.pesq_telefones add column if not exists demanda_id uuid references public.crm_demandas(id) on delete set null;

create or replace function public.pesq_tel_demanda_criar(p_tel uuid) returns uuid
language plpgsql security definer set search_path = public as $f$
declare t pesq_telefones; b pesq_base; v_resp text[]; did uuid;
begin
  select * into t from pesq_telefones where id = p_tel;
  if not found or t.atualizado_em is not null then return null; end if;
  select * into b from pesq_base where id = t.base_id;
  select coalesce(array_agg(u.nome order by u.nome), '{}') into v_resp
    from crm_usuario_unidades uu join crm_usuarios u on u.id = uu.usuario_id
   where uu.unidade = t.unidade and uu.papel = 'secretaria' and coalesce(u.ativo, true);
  if cardinality(v_resp) = 0 then
    select coalesce(array_agg(u.nome order by u.nome), '{}') into v_resp
      from crm_usuario_unidades uu join crm_usuarios u on u.id = uu.usuario_id
     where uu.unidade = t.unidade and uu.papel = 'coordenacao' and coalesce(u.ativo, true);
  end if;
  insert into crm_demandas (titulo, descricao, prioridade, prazo, status, origem, criado_por, responsaveis, unidade)
  values ('Atualizar telefone no CNA Box: ' || coalesce(b.aluno_nome, 'aluno'),
          'Pedido na pesquisa de satisfação em ' || to_char(t.pedido_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') || '.' || chr(10) ||
          'Aluno: ' || coalesce(b.aluno_nome, '-') || chr(10) ||
          'Turma: ' || coalesce(b.turma_codigo, '-') || chr(10) ||
          'Responsável: ' || coalesce(b.responsavel_nome, '-') || chr(10) || chr(10) ||
          'O número novo está em Operação › Telefones do Box (não fica nesta demanda de propósito). ' ||
          'Depois de trocar no CNA Box, conclua esta demanda ou marque "Atualizado no Box" na lista: um fecha o outro.',
          'media', pesq_dias_uteis(current_date, 2), 'pendente', 'pesquisa', 'Pesquisa de satisfação', v_resp, t.unidade)
  returning id into did;
  update pesq_telefones set demanda_id = did where id = t.id;
  return did;
end $f$;

-- lado do telefone: novo pedido cria demanda; "Atualizado no Box" conclui; desfazer reabre
create or replace function public.pesq_tel_demanda_tg() returns trigger
language plpgsql security definer set search_path = public as $f$
declare st text;
begin
  if new.demanda_id is not null then select status into st from crm_demandas where id = new.demanda_id; end if;
  if tg_op = 'INSERT' or (new.wa_novo is distinct from old.wa_novo and new.atualizado_em is null) then
    if new.demanda_id is null or st is null or st = 'concluida' then perform pesq_tel_demanda_criar(new.id); end if;
    return null;
  end if;
  if old.atualizado_em is null and new.atualizado_em is not null and st is not null and st <> 'concluida' then
    update crm_demandas set status = 'concluida', concluida_em = now(), concluida_por = coalesce(new.atualizado_por, 'Telefones do Box')
     where id = new.demanda_id;
  elsif old.atualizado_em is not null and new.atualizado_em is null and st = 'concluida' then
    update crm_demandas set status = 'pendente', concluida_em = null, concluida_por = null where id = new.demanda_id;
  end if;
  return null;
end $f$;
drop trigger if exists z_pesq_tel_demanda_tg on public.pesq_telefones;
create trigger z_pesq_tel_demanda_tg after insert or update of wa_novo, atualizado_em on public.pesq_telefones
  for each row execute function public.pesq_tel_demanda_tg();

-- lado da demanda: concluir marca o telefone como atualizado; reabrir desfaz
create or replace function public.pesq_demanda_tel_tg() returns trigger
language plpgsql security definer set search_path = public as $f$
begin
  if new.status = 'concluida' and old.status is distinct from 'concluida' then
    update pesq_telefones set atualizado_em = now(), atualizado_por = coalesce(new.concluida_por, 'Demandas')
     where demanda_id = new.id and atualizado_em is null;
  elsif old.status = 'concluida' and new.status is distinct from 'concluida' then
    update pesq_telefones set atualizado_em = null, atualizado_por = null
     where demanda_id = new.id and atualizado_em is not null;
  end if;
  return null;
end $f$;
drop trigger if exists z_pesq_demanda_tel_tg on public.crm_demandas;
create trigger z_pesq_demanda_tel_tg after update of status on public.crm_demandas
  for each row when (new.origem = 'pesquisa') execute function public.pesq_demanda_tel_tg();

revoke all on function public.pesq_tel_demanda_criar(uuid) from public, anon, authenticated;
revoke all on function public.pesq_tel_demanda_tg() from public, anon, authenticated;
revoke all on function public.pesq_demanda_tel_tg() from public, anon, authenticated;

-- carga: pedidos já existentes e ainda não atualizados
select public.pesq_tel_demanda_criar(id) from public.pesq_telefones where demanda_id is null and atualizado_em is null;

notify pgrst, 'reload schema';