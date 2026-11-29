# Prompt para continuar no Claude Code

Cole o texto abaixo no Claude Code, aberto na pasta deste repositório (`comissoes-rededocampo`).

---

Você vai continuar o desenvolvimento do sistema interno de comissões da agropecuária **Rede do Campo · Trato Bom** (matriz em Itanhandu, filial em Pouso Alto). A versão 1 já está neste repositório e no ar: site estático no GitHub Pages (`index.html`, `app.js`, `styles.css`, `config.js`), usando Supabase (Auth + Postgres com RLS). O banco está em `supabase/schema.sql`. O mockup aprovado está em https://claude.ai/artifact/XnD8jzN9vazLhJgUNtsA1m. Siga o visual dele: cores da logo, versões web e celular.

**Regras de negócio (não invente outras; pergunte se faltar algo):**
- O administrador (Matheus) lança todo mês, para cada vendedor: meta, total vendido e comissão. A comissão já vem calculada de outro sistema da loja, por segmento; aqui entra só o valor total.
- O sistema calcula: % da meta, média dos últimos 3 meses (vendedor novo usa os meses que tiver), totais por unidade.
- Comissão geral (colaboradores fora de vendas): percentual sobre o total vendido da unidade-base, só se a unidade bater a **meta da loja** (definida pelo administrador, por unidade e por mês). Se não bater, fica zerada. Andréa (financeiro): 0,03% sobre Itanhandu. Ismael (gerente de Pouso Alto): 0,05% sobre Pouso Alto. Os percentuais são cadastrados por pessoa.
- Perfis: administrador, vendedor, colaborador da comissão geral, financeiro. Cada um vê só o que é seu.
- Fechamento: ao fechar, o mês trava e o relatório é liberado ao financeiro. O prazo de pagamento é o 5º dia útil do mês seguinte, editável por causa de feriados. Reabrir para corrigir gera uma "versão corrigida". Toda alteração fica registrada.
- O financeiro (Andreia) vê o total a pagar por unidade, imprime ou salva em PDF e marca cada pagamento como pago.

**Próximas tarefas, nesta ordem:**
1. **E-mails automáticos** via Gmail da loja (SMTP com senha de app; nunca coloque a senha no repositório, use os secrets do Supabase). Use uma Supabase Edge Function. Ao fechar o mês: resumo individual para cada vendedor e colaborador, e relatório completo para o financeiro. Inclua botões para enviar a comissão de uma pessoa, enviar para todos e enviar ao financeiro agora, com reenvio permitido. Layout do e-mail igual ao mockup.
2. **Avisos:** o administrador publica um aviso (título, mensagem, destinatários: todos, por perfil ou por unidade; opção de fixar até uma data). O aviso aparece no topo do painel de cada pessoa e, opcionalmente, vai por e-mail. Mostrar "lido por X de Y".
3. **Metas do ano:** planejamento mensal de 12 meses por vendedor e meta da loja por unidade. O lançamento puxa a meta do mês automaticamente.
4. Envio automático do convite por e-mail. Hoje o administrador cadastra a pessoa em "Pessoas e permissões", copia o convite e manda por WhatsApp, e a pessoa cria a senha em "Primeiro acesso". Um gatilho no banco só aceita e-mails cadastrados.
5. Importação de planilha (CSV/Excel) do sistema de vendas.

Antes de mudar o banco, crie migrações novas em `supabase/` sem apagar dados. Teste as regras de RLS com usuários de cada perfil.
