import { chromium } from 'playwright';
import assert from 'node:assert/strict';
// Tela 'Esse número não está no nosso cadastro' (14/12/2026). Uso: PESQ_HTML=/caminho/index.html node qa/naoachou.mjs (Playwright; chamadas simuladas)
// Cobre: 380 px claro e escuro e 1440 px; turma com 1 toque; caminho CPF (fechado por padrão, abre pelo link, com aviso abre já aberto);
// anônimo sem cadastro vai direto para turma.
import { pathToFileURL } from 'node:url';
const FILE = pathToFileURL(process.env.PESQ_HTML).href;
const SHOTS = process.env.SHOTS || '/tmp';
const TURMAS = { turmas: [{ token: 'tt1', nivel: 'Kids', periodo: 'Seg e Qua 14h', estagio: 'Kids 2' }] };
const browser = await chromium.launch();

async function abre({ width = 380, scheme = 'light', anon = false } = {}) {
  const ctx = await browser.newContext({ viewport: { width, height: 820 }, colorScheme: scheme });
  const chamadas = [];
  await ctx.route('**/functions/v1/**', async r => {
    const fn = r.request().url().split('/').pop(); const b = JSON.parse(r.request().postData() || '{}');
    chamadas.push([fn, b]);
    if (fn === 'pesq-identificar') {
      const body = b.acao === 'cpf' ? (b.cpf.startsWith('111') ? { alunos: [] } : { alunos: [{ token: 't1', nome: 'Ana', estagio: 'Kids 2', formato: 'presencial' }] })
        : b.acao === 'turmas' ? TURMAS : { resposta_id: 'r1', sessao: 's1', alunos: [], retomada: false };
      return r.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(body) });
    }
    return r.fulfill({ status: 200, contentType: 'application/json', body: '{"ok":true}' });
  });
  const page = await ctx.newPage();
  const erros = []; page.on('pageerror', e => erros.push(String(e)));
  await page.goto(FILE); await page.evaluate(() => localStorage.clear()); await page.reload();
  if (anon) await page.click('[data-a="anon"]');
  await page.fill('#wa', '21988887777'); await page.click('[data-a="comecar"]');
  return { ctx, page, chamadas, erros };
}

// 1. Tela nova: textos, CPF fechado por padrão, sem travessão, capturas
for (const [width, scheme] of [[380, 'light'], [380, 'dark'], [1440, 'light']]) {
  const { ctx, page, erros } = await abre({ width, scheme });
  await page.waitForSelector('[data-a="semcpf"]');
  assert.equal(await page.textContent('h1'), 'Esse número não está no nosso cadastro');
  assert.equal(await page.textContent('.titulo p'), 'Sem problema, você responde do mesmo jeito. Só escolha a turma do aluno.');
  assert.equal(await page.$eval('[data-a="semcpf"]', e => e.className + '|' + e.textContent), 'btn|Escolher a turma');
  assert.equal(await page.textContent('[data-a="prefirocpf"]'), 'Prefiro buscar pelo CPF');
  assert.equal(await page.$('#cpf'), null, 'CPF fechado por padrão');
  assert.equal(await page.$('[data-a="atualizawa"]'), null);
  assert.ok(!/[—–]/.test(await page.textContent('body')), 'sem travessão');
  await page.screenshot({ path: `${SHOTS}/naoachou-${width}-${scheme}.png`, fullPage: true });
  await page.click('[data-a="prefirocpf"]');
  assert.ok(await page.$('#cpf') && await page.$('[data-a="atualizawa"]'));
  assert.equal(await page.$eval('[data-a="buscacpf"]', e => e.className + '|' + e.textContent), 'btn2|Buscar cadastro');
  assert.equal(await page.evaluate(() => document.activeElement.id), 'cpf');
  assert.ok(!/[—–]/.test(await page.textContent('body')), 'sem travessão (aberto)');
  await page.screenshot({ path: `${SHOTS}/naoachou-${width}-${scheme}-cpf.png`, fullPage: true });
  assert.deepEqual(erros, []);
  console.log('tela', width, scheme, 'ok');
  await ctx.close();
}

// 2. Turma com 1 toque
{
  const { ctx, page, chamadas, erros } = await abre();
  await page.waitForSelector('[data-a="semcpf"]'); await page.click('[data-a="semcpf"]');
  await page.waitForSelector('text=Escolha a turma');
  assert.ok(chamadas.some(c => c[0] === 'pesq-identificar' && c[1].acao === 'turmas'));
  assert.deepEqual(erros, []); console.log('turma 1 toque ok'); await ctx.close();
}

// 3. Caminho CPF: CPF sem cadastro mostra aviso (e reabre aberto após recarregar), depois acha e vai para confirma
{
  const { ctx, page, chamadas, erros } = await abre();
  await page.waitForSelector('[data-a="prefirocpf"]'); await page.click('[data-a="prefirocpf"]');
  await page.fill('#cpf', '111.444.777-35'); await page.click('[data-a="buscacpf"]');
  await page.waitForSelector('.aviso.bad'); assert.ok(await page.$('#cpf'), 'aviso mantém aberto');
  // estado retomado com S.cpfMsg e cpfAberto falso: a tela abre já aberta
  await page.evaluate(() => { for (const k of Object.keys(localStorage)) { const s = JSON.parse(localStorage.getItem(k));
    if (s && s.tela) { s.tela = 'naoachou'; s.cpfAberto = false; s.cpfMsg = 'Não achamos cadastro com esse CPF. Confira os números ou escolha a turma.'; localStorage.setItem(k, JSON.stringify(s)); } } });
  await page.reload(); await page.click('[data-a="retomar"]'); await page.waitForSelector('[data-a="semcpf"]');
  assert.ok(await page.$('#cpf') && await page.$('.aviso.bad'), 'com S.cpfMsg, abre já aberto');
  await page.fill('#cpf', '529.982.247-25'); await page.click('[data-a="buscacpf"]');
  await page.waitForSelector('text=Encontramos seu cadastro');
  const c = chamadas.filter(x => x[0] === 'pesq-identificar' && x[1].acao === 'cpf').pop();
  assert.equal(c[1].atualizar_wa, true); assert.equal(c[1].resposta_id, 'r1');
  assert.deepEqual(erros, []); console.log('cpf ok'); await ctx.close();
}

// 4. Anônimo sem cadastro: direto para turma
{
  const { ctx, page, chamadas, erros } = await abre({ anon: true });
  await page.waitForSelector('text=Escolha a turma');
  assert.ok(!chamadas.some(c => c[0] === 'pesq-resposta-salvar' && c[1].tela === 'naoachou'), 'não passa por naoachou');
  assert.equal(await page.$('#cpf'), null);
  assert.equal(chamadas.find(c => c[1].acao === 'wa')[1].anonimo, true);
  assert.deepEqual(erros, []); console.log('anonimo ok'); await ctx.close();
}
await browser.close();
