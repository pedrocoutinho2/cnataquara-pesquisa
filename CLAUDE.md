# CLAUDE.md · cnataquara-pesquisa

Instruções permanentes para sessões do Claude neste repo.

## O que é

Pesquisa de satisfação dos alunos do CNA (rede). Página pública sem build:
`index.html` com **um** bloco `<script>` inline. Edge Functions em
`supabase/functions/` (`pesq-identificar`, `pesq-resposta-salvar`,
`pesq-indicacao-criar`, `pesq-base-importar`, `_pesq`). SQL versionado em `sql/`.
Teste de tela em `qa/naoachou.mjs` (Playwright, chamadas simuladas).

- Produção: https://pesquisa.cnataquara.com.br (`CNAME`)
- Supabase: `gpnwmsnayrqjcmhqrtpx` (base única da rede, o mesmo do CRM)

Antes de commitar: `node --check` no `<script>` do `index.html`.

## Unidade

Configuração por unidade fica na constante `UNIDADES` do `index.html`
(`nome`, `controlador`, `email` do LGPD, `dominio`). **Proibido `if` por nome
ou slug de unidade**: unidade nova entra só na config.

**Resolução da unidade (desde 19/12/2026, igual em testedenivel, escape e
pesquisa), nesta ordem:**

1. `?u=<slug>` que exista em `UNIDADES`;
2. unidade cujo `dominio` casa com `location.hostname` (igual ou terminando em
   `"." + dominio`): `cnataquara.com.br` = taquara, `cnaqueimados.com.br` =
   queimados;
3. `taquara`.

Hoje a página continua em `pesquisa.cnataquara.com.br` com `?u=`; o passo 2
deixa pronto para um subdomínio por unidade, que **não está ligado** (decisão
de 19/12: só `app.` foi para o sistema).

Jardim América ainda não está em `UNIDADES`: falta controlador (razão social)
e e-mail LGPD [CONFIRMAR]. Sem isso, `?u=jardim-america` cai em taquara.
