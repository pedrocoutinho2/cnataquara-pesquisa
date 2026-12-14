import { chromium } from 'playwright';
import assert from 'node:assert/strict';
// Tela 'Não achamos esse número' (14/12/2026). Uso: PESQ_HTML=/caminho/index.html node qa/naoachou.mjs (Playwright; chamadas simuladas)
import { pathToFileURL } from 'node:url';
const FILE = pathToFileURL(process.env.PESQ_HTML).href;
const browser = await chromium.launch();
for (const scheme of ['light', 'dark']) {
  const ctx = await browser.newContext({ viewport: { width: 380, height: 820 }, colorScheme: scheme });
  const chamadas = [];
  await ctx.route('**/functions/v1/**', async r => {
    const fn = r.request().url().split('/').pop(); const b = JSON.parse(r.request().postData() || '{}');
    chamadas.push([fn, b]);
    if (fn === 'pesq-identificar') return r.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(b.acao === 'cpf'
      ? { alunos: [{ token: 't1', nome: 'Ana', estagio: 'Kids 2', formato: 'presencial' }] } : { resposta_id: 'r1', sessao: 's1', alunos: [], retomada: false }) });
    return r.fulfill({ status: 200, contentType: 'application/json', body: '{"ok":true}' });
  });
  const page = await ctx.newPage();
  const erros = []; page.on('pageerror', e => erros.push(String(e)));
  await page.goto(FILE); await page.evaluate(() => localStorage.clear()); await page.reload();
  await page.fill('#wa', '21988887777'); await page.click('[data-a="comecar"]');
  await page.waitForSelector('[data-a="semcpf"]');
  await page.waitForTimeout(200);
  assert.ok(chamadas.some(c => c[0] === 'pesq-resposta-salvar' && c[1].tela === 'naoachou' && c[1].resposta_id === 'r1'), 'grava naoachou ao entrar');
  const b = await page.$eval('[data-a="semcpf"]', e => ({ tag: e.tagName, cls: e.className, txt: e.textContent, w: e.getBoundingClientRect().width, h: e.getBoundingClientRect().height }));
  const p = await page.$eval('[data-a="buscacpf"]', e => ({ w: e.getBoundingClientRect().width, h: e.getBoundingClientRect().height }));
  assert.equal(b.cls, 'btn2'); assert.equal(b.txt, 'Não tenho o CPF agora: escolher a turma');
  assert.equal(b.w, p.w); assert.ok(Math.abs(b.h - p.h) <= 4, 'mesma largura e altura parecida');
  const txt = await page.textContent('body'); assert.ok(!/[—–]/.test(txt), 'sem travessão');
  await page.screenshot({ path: `${process.env.SHOTS || '/tmp'}/naoachou-${scheme}.png`, fullPage: true });
  await page.fill('#cpf', '529.982.247-25'); await page.click('[data-a="buscacpf"]');
  await page.waitForSelector('text=Encontramos seu cadastro'); await page.waitForTimeout(200);
  assert.ok(chamadas.some(c => c[0] === 'pesq-resposta-salvar' && c[1].tela === 'confirma' && !c[1].alunos), 'grava confirma ao entrar');
  assert.deepEqual(erros, []);
  console.log(scheme, 'ok', JSON.stringify(b), JSON.stringify(p));
  await ctx.close();
}
await browser.close();
