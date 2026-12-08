-- Módulos da pesquisa na tela de permissões do CRM (rede).
insert into public.crm_modulos (modulo, nome, grupo, ordem) values
  ('indicacoes', 'Indicações', 'Comercial', 47),
  ('pesquisa_tel', 'Pesquisa · telefones para atualizar', 'Operação', 112),
  ('pesquisa', 'Pesquisa de satisfação', 'Gestão', 139)
on conflict do nothing;
