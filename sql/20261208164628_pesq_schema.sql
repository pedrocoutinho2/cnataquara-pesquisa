-- Pesquisa de satisfação · schema (rede). Base gpnwmsnayrqjcmhqrtpx (CRM CNA).
-- Regras: coluna unidade em tudo que é dado de unidade; RLS ligada e SEM policy
-- (anon e authenticated não leem nem escrevem nada); acesso só por:
--   * funções pesq_srv_* (service_role, chamadas pelas Edge Functions, que guardam o salt)
--   * RPCs pesq_crm_* (anon com token de sessão do CRM, validado por crm_exige)
-- WhatsApp e CPF da base entram só como HMAC calculado na Edge Function.

-- ---------------------------------------------------------------- tabelas
create table public.pesq_rodadas (
  id uuid primary key default gen_random_uuid(),
  unidade text not null,
  nome text not null,
  inicio date,
  fim date,
  ativa boolean not null default false,
  questionario_versao text not null,
  contato_wa text,                       -- WhatsApp da unidade mostrado ao detrator anônimo
  criado_em timestamptz not null default now(),
  unique (unidade, nome)
);
create unique index pesq_rodadas_uma_ativa on public.pesq_rodadas (unidade) where ativa;

create table public.pesq_questionarios (
  versao text not null,
  publico text not null check (publico in ('responsavel','aluno')),
  perguntas jsonb not null,
  criado_em timestamptz not null default now(),
  primary key (versao, publico)
);

create table public.pesq_base (
  id uuid primary key default gen_random_uuid(),
  rodada_id uuid not null references public.pesq_rodadas(id) on delete cascade,
  unidade text not null,
  aluno_nome text not null,
  responsavel_nome text,
  turma_codigo text not null,
  periodo text,                          -- dia e horário, como vem do Box
  segmento text,                         -- "Curso" do Box: Infantil, Adulto...
  nivel text,                            -- "Nível" do Box: Kids, Teens, Master In English...
  estagio text,                          -- "Estágio" do Box: Teen UP 3...
  professor text,
  formato text not null check (formato in ('presencial','conecta')),
  idioma text,
  menor boolean not null,
  idade smallint,
  criado_em timestamptz not null default now()
);
create index pesq_base_rodada on public.pesq_base (rodada_id);

create table public.pesq_base_chaves (
  base_id uuid not null references public.pesq_base(id) on delete cascade,
  rodada_id uuid not null references public.pesq_rodadas(id) on delete cascade,
  unidade text not null,
  tipo text not null check (tipo in ('wa_aluno','wa_resp_pedag','wa_resp_fin','cpf_aluno','cpf_resp_pedag','cpf_resp_fin')),
  hash text not null,
  primary key (base_id, tipo, hash)
);
create index pesq_base_chaves_hash on public.pesq_base_chaves (rodada_id, hash);

create table public.pesq_respostas (
  id uuid primary key default gen_random_uuid(),
  rodada_id uuid not null references public.pesq_rodadas(id),
  unidade text not null,
  chave text not null,                   -- hmac(salt da rodada, 'wa:' || wa_chave)
  sessao_hash text not null,             -- sha256 do segredo de sessão da resposta
  publico text check (publico in ('responsavel','aluno')),
  anonimo boolean not null default false,
  conferida boolean not null default false,
  status text not null default 'parcial' check (status in ('parcial','concluida')),
  ultima_tela text,
  respostas jsonb not null default '{}'::jsonb,
  nps smallint check (nps between 0 and 10),
  pede_retorno boolean,
  contato_wa text,
  respondente_nome text,
  demanda_status text check (demanda_status in ('pendente','criada','descartada')),
  demanda_id uuid,
  iniciada_em timestamptz not null default now(),
  atualizada_em timestamptz not null default now(),
  concluida_em timestamptz,
  unique (rodada_id, chave),
  constraint pesq_respostas_anonimo_sem_contato check (not anonimo or (contato_wa is null and respondente_nome is null))
);
create index pesq_respostas_rodada on public.pesq_respostas (rodada_id, status);

create table public.pesq_avaliacoes (
  id uuid primary key default gen_random_uuid(),
  resposta_id uuid not null references public.pesq_respostas(id) on delete cascade,
  unidade text not null,
  ref text not null,                     -- opaco, gerado no servidor; não revela o aluno
  base_id uuid references public.pesq_base(id) on delete set null,   -- null se anônimo ou não conferida
  turma_codigo text,
  nivel text,
  estagio text,
  professor text,
  formato text check (formato in ('presencial','conecta')),
  idioma text,
  conferida boolean not null default false,
  respostas jsonb not null default '{}'::jsonb,
  atualizada_em timestamptz not null default now(),
  unique (resposta_id, ref)
);
create index pesq_avaliacoes_resposta on public.pesq_avaliacoes (resposta_id);

create table public.pesq_indicacoes (
  id uuid primary key default gen_random_uuid(),
  unidade text not null,
  rodada_id uuid references public.pesq_rodadas(id),
  indicante_base_id uuid references public.pesq_base(id) on delete set null,
  indicante_nome text,
  indicante_wa text,
  indicante_wa_chave text not null,
  nome text not null,
  whatsapp text not null,
  wa_chave text not null,
  lead_id uuid,
  lead_preexistente boolean not null default false,
  duplicada boolean not null default false,  -- outra pessoa já tinha indicado o mesmo número: vale a primeira
  criado_em timestamptz not null default now()
);
create index pesq_indicacoes_unidade on public.pesq_indicacoes (unidade, wa_chave);
create index pesq_indicacoes_lead on public.pesq_indicacoes (lead_id);

create table public.pesq_indicacao_descontos (
  id uuid primary key default gen_random_uuid(),
  unidade text not null,
  indicante_wa_chave text not null,
  indicante_nome text,
  indicacao_id uuid not null references public.pesq_indicacoes(id),
  lead_id uuid not null unique,
  n_no_ciclo smallint not null check (n_no_ciclo between 1 and 5),
  percentual smallint not null check (percentual in (10,100)),
  criado_em timestamptz not null default now(),
  aplicado_em timestamptz,
  aplicado_por text
);

create table public.pesq_telefones (
  id uuid primary key default gen_random_uuid(),
  unidade text not null,
  rodada_id uuid references public.pesq_rodadas(id),
  base_id uuid not null references public.pesq_base(id) on delete cascade,
  wa_novo text not null,
  pedido_em timestamptz not null default now(),
  atualizado_em timestamptz,
  atualizado_por text,
  unique (base_id)
);

create table public.pesq_tentativas (
  ip_hash text not null,
  tipo text not null,
  janela timestamptz not null,
  n integer not null default 0,
  primary key (ip_hash, tipo, janela)
);

-- ---------------------------------------------------------------- segurança
do $$
declare t text;
begin
  foreach t in array array['pesq_rodadas','pesq_questionarios','pesq_base','pesq_base_chaves','pesq_respostas',
    'pesq_avaliacoes','pesq_indicacoes','pesq_indicacao_descontos','pesq_telefones','pesq_tentativas'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;

notify pgrst, 'reload schema';
