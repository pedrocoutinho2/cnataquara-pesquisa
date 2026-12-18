-- Base gpnwmsnayrqjcmhqrtpx (CRM CNA) · unidade: queimados
-- 18/12/2026 · Pesquisa de satisfação em Queimados: rodada 2026.2 com o mesmo questionário da Taquara (v2026.2).
-- contato_wa = WhatsApp da unidade em crm_configs (whatsapp_contato), não fixo no código.
insert into public.pesq_rodadas (unidade, nome, inicio, fim, ativa, questionario_versao, contato_wa)
select 'queimados', '2026.2', date '2026-12-18', date '2027-01-31', true, '2026.2',
       (select valor from crm_configs where unidade = 'queimados' and chave = 'whatsapp_contato')
on conflict (unidade, nome) do nothing;

-- Acesso às respostas (módulo pesquisa) para Danielle, coordenadora pedagógica de Queimados.
-- Exceção individual, casamento por e-mail, só na unidade queimados.
update crm_usuario_unidades uu
   set permissoes = coalesce(uu.permissoes, '{}'::jsonb) || '{"pesquisa":"total"}'::jsonb
  from crm_usuarios u
 where u.id = uu.usuario_id and uu.ativo
   and u.email = 'ped.queimados@cna.com.br' and uu.unidade = 'queimados';

notify pgrst, 'reload schema';
