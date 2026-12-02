// =====================================================================
// Função "aniversarios" (Supabase Edge Function) — e-mail de parabéns.
//
// Quem chama: o agendamento do banco (pg_cron), todo dia às 8h de Brasília.
// SEGURANÇA
//  • Só aceita a chamada com a chave interna "x-cron" (guardada no Vault do
//    banco, nome "aniversario_cron"). Não tem chave neste arquivo.
//  • Usa a mesma conta do Brevo da função "enviar-email" (Secrets
//    BREVO_API_KEY, REMETENTE_EMAIL e REMETENTE_NOME).
//  • Não manda duas vezes no mesmo dia para a mesma pessoa (tabela "envios").
//  • {"previa": true} devolve o HTML do e-mail sem enviar (para conferir).
// =====================================================================
import { createClient } from 'npm:@supabase/supabase-js@2';

const SITE = 'https://matheuslsouza177-bit.github.io/comissoes-rededocampo/';
const json = (o: unknown, status = 200) => new Response(JSON.stringify(o), { status, headers: { 'Content-Type': 'application/json' } });
const esc = (s: string) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]!));
const UNID: Record<string, string> = { ita: 'Itanhandu', pa: 'Pouso Alto' };

export function emailAniversario(nome: string, unidade?: string) {
  const F = 'font-family:Barlow,Arial,Helvetica,sans-serif', FC = "font-family:'Barlow Condensed','Arial Narrow',Arial,sans-serif";
  const cores = ['#B9C82C', '#F2C230', '#2E9E3E', '#E8743B', '#B9C82C', '#F2C230', '#2E9E3E', '#E8743B', '#B9C82C', '#F2C230', '#2E9E3E', '#E8743B'];
  const confete = `<table role="presentation" cellpadding="0" cellspacing="0" align="center" style="margin:0 auto"><tr>${cores.map((c, i) => `<td style="padding:0 5px"><div style="width:${i % 3 === 0 ? 10 : 7}px;height:${i % 3 === 0 ? 10 : 7}px;border-radius:50%;background:${c};font-size:0;line-height:0">&nbsp;</div></td>`).join('')}</tr></table>`;
  const n = esc(nome);
  return `<!doctype html><html lang="pt-BR"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Feliz aniversário, ${n}!</title></head>
<body style="margin:0;padding:0;background:#F6F4EE">
<div style="display:none;max-height:0;overflow:hidden">A equipe Rede do Campo deseja um feliz aniversário!</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#F6F4EE"><tr><td align="center" style="padding:24px 12px">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:600px">
<tr><td style="background:#0B3D22;border-radius:18px 18px 0 0;padding:24px 24px 30px" align="center">
<table role="presentation" cellpadding="0" cellspacing="0"><tr><td style="background:#ffffff;border-radius:14px;padding:10px 18px"><img src="${SITE}logo.png" width="170" alt="Rede do Campo · Trato Bom" style="display:block;width:170px;height:auto;border:0"></td></tr></table>
<div style="height:22px;line-height:22px;font-size:0">&nbsp;</div>${confete}
<div style="font-size:64px;line-height:1.1;margin:18px 0 6px">🎂</div>
<div style="${FC};color:#B9C82C;font-size:14px;letter-spacing:3px;text-transform:uppercase;font-weight:600">Hoje o dia é seu</div>
<h1 style="${FC};margin:8px 0 0;color:#ffffff;font-size:40px;line-height:1.05;font-weight:700">Feliz aniversário,<br><span style="color:#F2C230">${n}!</span></h1>
<div style="height:18px;line-height:18px;font-size:0">&nbsp;</div>${confete}
</td></tr>
<tr><td style="background:#ffffff;border:1px solid #E7E2D6;border-top:0;padding:28px 26px 8px">
<p style="${F};margin:0;font-size:17px;line-height:1.6;color:#2B2620">Hoje é um dia especial e toda a equipe da <b style="color:#0B3D22">Rede do Campo</b> quer celebrar com você!</p>
<p style="${F};margin:14px 0 0;font-size:17px;line-height:1.6;color:#2B2620">Obrigado por fazer parte do nosso time${unidade && UNID[unidade] ? ` em <b>${UNID[unidade]}</b>` : ''}. Que o seu novo ano venha com muita saúde, alegria, conquistas e boas colheitas. 🌱</p>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin:22px 0 6px"><tr><td style="background:#FCF3C4;border-radius:14px;padding:18px 20px" align="center">
<div style="${FC};font-size:24px;line-height:1.2;color:#5C4A00;font-weight:700">Parabéns e muitas felicidades! 🎉</div>
</td></tr></table>
</td></tr>
<tr><td style="background:#ffffff;border:1px solid #E7E2D6;border-top:0;border-radius:0 0 18px 18px;padding:12px 26px 26px">
<p style="${F};margin:0;font-size:15px;line-height:1.5;color:#6B6358">Com carinho,<br><b style="color:#0B3D22">Equipe Rede do Campo - Trato Bom</b></p>
</td></tr>
<tr><td align="center" style="${F};padding:16px 8px;color:#6B6358;font-size:13px"><b style="color:#0B3D22">Rede do Campo - Trato Bom</b><br>Matriz Itanhandu · Filial Pouso Alto</td></tr>
</table></td></tr></table></body></html>`;
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') return json({ erro: 'METODO' }, 405);
  const sb = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });

  // 1) Só o agendamento (chave interna do Vault)
  const { data: seg } = await sb.rpc('segredo_aniversario');
  if (!seg || req.headers.get('x-cron') !== seg) return json({ erro: 'NAO_AUTORIZADO' }, 401);

  let body: any = {};
  try { body = await req.json(); } catch { /* corpo vazio */ }
  if (body?.previa) return new Response(emailAniversario(String(body.nome || 'Fulano'), body.unidade), { headers: { 'Content-Type': 'text/html; charset=utf-8' } });

  const KEY = Deno.env.get('BREVO_API_KEY'), DE = Deno.env.get('REMETENTE_EMAIL');
  const NOME = Deno.env.get('REMETENTE_NOME') || 'Rede do Campo - Trato Bom';
  if (!KEY || !DE) return json({ erro: 'NAO_CONFIGURADO' }, 500);

  // 2) Aniversariantes de hoje (horário de Brasília)
  const { data: lista, error } = await sb.rpc('aniversariantes_email');
  if (error) return json({ erro: error.message }, 500);
  const hoje = new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Sao_Paulo' }).format(new Date()); // AAAA-MM-DD
  const inicio = new Date(`${hoje}T00:00:00-03:00`).toISOString();

  const resultados = [];
  for (const p of lista || []) {
    const para = String(p.email).trim().toLowerCase();
    const { count } = await sb.from('envios').select('id', { count: 'exact', head: true }).eq('tipo', 'aniversario').eq('para', para).eq('ok', true).gte('em', inicio);
    if (count) { resultados.push({ para, ok: true, ja: true }); continue; }
    const primeiro = String(p.nome || p.nome_completo || '').trim().split(/\s+/)[0] || 'colega';
    const assunto = `Feliz aniversário, ${primeiro}! 🎂`;
    let ok = false, erro: string | null = null;
    try {
      const r = await fetch('https://api.brevo.com/v3/smtp/email', {
        method: 'POST',
        headers: { 'api-key': KEY, 'Content-Type': 'application/json', accept: 'application/json' },
        body: JSON.stringify({
          sender: { name: NOME, email: DE }, replyTo: { name: NOME, email: DE },
          to: [{ email: para, name: p.nome_completo || p.nome }],
          subject: assunto,
          textContent: `Feliz aniversário, ${primeiro}!\n\nHoje é um dia especial e toda a equipe da Rede do Campo quer celebrar com você. Que o seu novo ano venha com muita saúde, alegria, conquistas e boas colheitas.\n\nParabéns e muitas felicidades!\n\nCom carinho,\nEquipe Rede do Campo - Trato Bom`,
          htmlContent: emailAniversario(primeiro, p.unidade),
        }),
      });
      ok = r.ok; if (!ok) erro = (await r.text()).slice(0, 300);
    } catch (e) { erro = String(e).slice(0, 300); }
    await sb.from('envios').insert({ para, assunto, tipo: 'aniversario', ok, erro });
    resultados.push({ para, ok, erro });
  }
  return json({ ok: true, hoje, aniversariantes: (lista || []).length, resultados });
});
