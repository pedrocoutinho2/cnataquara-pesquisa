-- Pesquisa de satisfação · funções de servidor (só service_role, chamadas pelas Edge Functions).
-- Toda regra de gravação mora aqui. A Edge Function só calcula HMAC e valida formato.

create or replace function public.pesq_srv_rodada_ativa(p_unidade text)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', id, 'nome', nome, 'versao', questionario_versao, 'contato_wa', contato_wa, 'unidade', unidade)
    from pesq_rodadas where unidade = p_unidade and ativa limit 1
$$;

-- Limite de tentativas por IP (hash) e tipo, na hora corrente. Devolve true se ainda pode.
create or replace function public.pesq_srv_limite(p_ip_hash text, p_tipo text, p_max int)
returns boolean language plpgsql security definer set search_path = public as $$
declare v int; j timestamptz := date_trunc('hour', now());
begin
  insert into pesq_tentativas (ip_hash, tipo, janela, n) values (p_ip_hash, p_tipo, j, 1)
  on conflict (ip_hash, tipo, janela) do update set n = pesq_tentativas.n + 1
  returning n into v;
  delete from pesq_tentativas where janela < now() - interval '2 days';
  return v <= p_max;
end $$;

-- Alunos da rodada cujos hashes batem. Devolve tipos casados, para a Edge Function
-- decidir o texto ("suas aulas" / "as aulas do X") e o público.
create or replace function public.pesq_srv_buscar(p_rodada uuid, p_hashes text[])
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x order by x->>'aluno_nome'), '[]'::jsonb) from (
    select jsonb_build_object(
      'base_id', b.id, 'aluno_nome', b.aluno_nome, 'turma_codigo', b.turma_codigo,
      'nivel', b.nivel, 'estagio', b.estagio, 'idioma', b.idioma, 'formato', b.formato,
      'menor', b.menor, 'tipos', array_agg(distinct c.tipo)) x
    from pesq_base_chaves c join pesq_base b on b.id = c.base_id
    where c.rodada_id = p_rodada and c.hash = any(p_hashes)
    group by b.id
  ) s
$$;

create or replace function public.pesq_srv_base_um(p_rodada uuid, p_base uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select to_jsonb(b) - 'criado_em' from pesq_base b where b.id = p_base and b.rodada_id = p_rodada
$$;

-- Turmas da rodada para quem não tem CPF (escolhe curso, depois dia e horário).
create or replace function public.pesq_srv_turmas(p_rodada uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(t order by t->>'nivel', t->>'periodo'), '[]'::jsonb) from (
    select jsonb_build_object('turma_codigo', turma_codigo, 'nivel', min(nivel), 'estagio', min(estagio),
             'periodo', trim(min(periodo)), 'idioma', min(idioma), 'formato', min(formato)) t
      from pesq_base where rodada_id = p_rodada and formato = 'presencial'
     group by turma_codigo
  ) s
$$;

-- Abre ou reabre a resposta da pessoa (uma por chave por rodada). Reabrir troca o
-- segredo de sessão e mantém o que já foi respondido (regra 2: cobra, não bloqueia).
create or replace function public.pesq_srv_resposta_abrir(
  p_rodada uuid, p_chave text, p_sessao_hash text, p_anonimo boolean, p_tela text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r pesq_respostas; v_un text; novo boolean;
begin
  select unidade into v_un from pesq_rodadas where id = p_rodada and ativa;
  if v_un is null then raise exception 'rodada_inativa' using errcode = 'P0001'; end if;
  select * into r from pesq_respostas where rodada_id = p_rodada and chave = p_chave;
  novo := not found;
  if novo then
    insert into pesq_respostas (rodada_id, unidade, chave, sessao_hash, anonimo, ultima_tela)
    values (p_rodada, v_un, p_chave, p_sessao_hash, p_anonimo, p_tela) returning * into r;
  else
    update pesq_respostas set sessao_hash = p_sessao_hash, anonimo = p_anonimo,
           contato_wa = case when p_anonimo then null else contato_wa end,
           respondente_nome = case when p_anonimo then null else respondente_nome end,
           ultima_tela = p_tela, atualizada_em = now()
     where id = r.id returning * into r;
    if p_anonimo then
      update pesq_avaliacoes set base_id = null where resposta_id = r.id;
    end if;
  end if;
  return jsonb_build_object('id', r.id, 'novo', novo, 'status', r.status);
end $$;

-- Salva uma tela. p_avaliacoes: [{ref, base_id|null, turma_codigo, nivel, estagio, professor,
-- formato, idioma, conferida, respostas}], já resolvidos e validados pela Edge Function.
create or replace function public.pesq_srv_resposta_salvar(
  p_id uuid, p_sessao_hash text, p_tela text, p_publico text, p_conferida boolean,
  p_respostas jsonb, p_nps smallint, p_avaliacoes jsonb, p_concluir boolean,
  p_pede_retorno boolean, p_contato_wa text, p_respondente text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r pesq_respostas; a jsonb;
begin
  select * into r from pesq_respostas where id = p_id for update;
  if not found or r.sessao_hash <> p_sessao_hash then
    raise exception 'sessao_invalida' using errcode = 'P0001';
  end if;
  if not exists (select 1 from pesq_rodadas where id = r.rodada_id and ativa) then
    raise exception 'rodada_inativa' using errcode = 'P0001';
  end if;

  update pesq_respostas set
    ultima_tela = coalesce(p_tela, ultima_tela),
    publico = coalesce(p_publico, publico),
    conferida = coalesce(p_conferida, conferida),
    respostas = respostas || coalesce(p_respostas, '{}'::jsonb),
    nps = coalesce(p_nps, nps),
    pede_retorno = coalesce(p_pede_retorno, pede_retorno),
    respondente_nome = case when anonimo then null else coalesce(p_respondente, respondente_nome) end,
    contato_wa = case when anonimo then null else coalesce(p_contato_wa, contato_wa) end,
    status = case when p_concluir then 'concluida' else status end,
    concluida_em = case when p_concluir then now() else concluida_em end,
    atualizada_em = now()
  where id = p_id returning * into r;

  -- Nota de 0 a 6 identificada vira candidata a demanda (modo sugestão, regra 3).
  if r.status = 'concluida' and not r.anonimo and r.nps between 0 and 6 and r.demanda_status is null then
    update pesq_respostas set demanda_status = 'pendente' where id = p_id;
  elsif r.nps > 6 and r.demanda_status = 'pendente' then
    update pesq_respostas set demanda_status = null where id = p_id;
  end if;

  for a in select * from jsonb_array_elements(coalesce(p_avaliacoes, '[]'::jsonb)) loop
    insert into pesq_avaliacoes (resposta_id, unidade, ref, base_id, turma_codigo, nivel, estagio,
                                 professor, formato, idioma, conferida, respostas)
    values (p_id, r.unidade, a->>'ref',
            case when r.anonimo then null else nullif(a->>'base_id','')::uuid end,
            a->>'turma_codigo', a->>'nivel', a->>'estagio', a->>'professor', a->>'formato',
            a->>'idioma', coalesce((a->>'conferida')::boolean, false), coalesce(a->'respostas', '{}'::jsonb))
    on conflict (resposta_id, ref) do update set
      respostas = pesq_avaliacoes.respostas || excluded.respostas,
      base_id = excluded.base_id, atualizada_em = now();
  end loop;

  -- Aluno desmarcado na tela de confirmação sai da resposta.
  if p_tela = 'confirma' and p_avaliacoes is not null then
    delete from pesq_avaliacoes where resposta_id = p_id
       and ref not in (select x->>'ref' from jsonb_array_elements(p_avaliacoes) x);
  end if;

  return jsonb_build_object('ok', true, 'status', r.status);
end $$;

-- Pedido de troca de telefone (secretaria troca no Box e marca no CRM).
create or replace function public.pesq_srv_telefone(p_rodada uuid, p_base_ids uuid[], p_wa_novo text)
returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
  insert into pesq_telefones (unidade, rodada_id, base_id, wa_novo)
  select b.unidade, b.rodada_id, b.id, p_wa_novo from pesq_base b
   where b.rodada_id = p_rodada and b.id = any(p_base_ids)
  on conflict (base_id) do update set wa_novo = excluded.wa_novo, pedido_em = now(),
                                      atualizado_em = null, atualizado_por = null;
  get diagnostics n = row_count;
  return n;
end $$;

-- Indicação: vira lead (origem Indicação) ou só vínculo, se o número já existe na unidade.
-- Sem ligação com pesq_respostas, para não quebrar o anônimo.
create or replace function public.pesq_srv_indicar(
  p_rodada uuid, p_indicante_base uuid, p_indicante_nome text, p_indicante_wa text,
  p_indicados jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_un text; v_rod text; i jsonb; k text; kind text; lid uuid; pre boolean; dup boolean; n int := 0;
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
              ' na pesquisa de satisfação ' || v_rod || '.')
      returning id into lid;
    end if;
    insert into pesq_indicacoes (unidade, rodada_id, indicante_base_id, indicante_nome, indicante_wa,
                                 indicante_wa_chave, nome, whatsapp, wa_chave, lead_id, lead_preexistente, duplicada)
    values (v_un, p_rodada, p_indicante_base, nullif(trim(p_indicante_nome), ''), p_indicante_wa, kind,
            trim(i->>'nome'), i->>'whatsapp', k, lid, pre and not dup, dup);
    n := n + 1;
  end loop;
  return jsonb_build_object('ok', true, 'n', n);
end $$;

-- Importação da base (hashes já calculados na Edge Function). Substitui a base da rodada.
create or replace function public.pesq_srv_base_importar(p_rodada uuid, p_linhas jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_un text; l jsonb; bid uuid; c jsonb; n int := 0; nc int := 0;
begin
  select unidade into v_un from pesq_rodadas where id = p_rodada;
  if v_un is null then raise exception 'rodada_inexistente' using errcode = 'P0001'; end if;
  if exists (select 1 from pesq_avaliacoes a join pesq_respostas r on r.id = a.resposta_id
              where r.rodada_id = p_rodada and a.base_id is not null) then
    raise exception 'rodada_com_respostas' using errcode = 'P0001';
  end if;
  delete from pesq_base where rodada_id = p_rodada;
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

-- Ticket de importação de uso único (gerado por quem já tem acesso de admin ao banco).
create table if not exists public.pesq_import_tickets (
  ticket_hash text primary key,
  rodada_id uuid not null references public.pesq_rodadas(id) on delete cascade,
  expira_em timestamptz not null,
  usado_em timestamptz
);
alter table public.pesq_import_tickets enable row level security;
revoke all on public.pesq_import_tickets from anon, authenticated;

create or replace function public.pesq_srv_ticket_usar(p_ticket_hash text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v uuid;
begin
  update pesq_import_tickets set usado_em = now()
   where ticket_hash = p_ticket_hash and usado_em is null and expira_em > now()
   returning rodada_id into v;
  return v;
end $$;

do $$
declare f record;
begin
  for f in select p.oid::regprocedure sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname like 'pesq\_srv\_%' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
  end loop;
end $$;

notify pgrst, 'reload schema';
