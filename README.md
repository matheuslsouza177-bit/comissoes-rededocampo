# Comissões · Rede do Campo — versão 1

Sistema interno de comissões (Itanhandu e Pouso Alto). Site estático (GitHub Pages) + Supabase (logins e banco de dados).

## Colocar no ar — passo a passo

### 1. Banco de dados (Supabase)
1. **SQL Editor → New query**: cole todo o `supabase/schema.sql` → **Run** ("Success").
2. **New query** de novo: abra `supabase/equipe.sql`, **troque `SEU-EMAIL@gmail.com` pelo seu e-mail** (minúsculas) → **Run**.
   Isso cadastra você como administrador e a equipe (quem não tem e-mail fica com um provisório).

### 2. Configurar o login (Supabase → Authentication)
1. **URL Configuration**: em **Site URL** e em **Redirect URLs** coloque
   `https://matheuslsouza177-bit.github.io/comissoes-rededocampo/`.
2. **Sign In / Providers → Email**: deixe **"Allow new users to sign up" LIGADO** e **"Confirm email" DESLIGADO** → **Save**.
   (Só quem você cadastrou consegue criar conta: o banco recusa qualquer outro e-mail.)

### 3. Seu primeiro acesso
Abra o site → **"Primeiro acesso? Criar minha senha"** → seu e-mail + senha. Pronto, você entra como administrador.
Em **Pessoas e permissões**: confira as permissões de cada um, troque os e-mails provisórios e use **Copiar convite** para mandar o link pelo WhatsApp.

### 4. Publicar o site (GitHub Pages)
1. No repositório: **Settings → Pages**.
2. Em **Source** escolha **Deploy from a branch**, branch **main**, pasta **/ (root)** → **Save**.
3. Em 1–2 minutos o site fica em `https://matheuslsouza177-bit.github.io/comissoes-rededocampo/`.

## Uso no mês
1. **Lançar comissões**: escolha o mês, digite a meta da loja de cada unidade e, para cada vendedor, meta, total vendido e comissão → **Salvar**.
2. **Relatórios e fechamento**: confira, ajuste o prazo (5º dia útil; mude se houver feriado) e clique **Fechar e liberar ao financeiro**. O mês trava.
3. A Andréa entra em **Comissões a pagar**, vê o total, imprime/salva PDF e marca cada pagamento.
4. Precisa corrigir? **Reabrir para correção**, ajuste e feche de novo (vira "versão corrigida"). Toda alteração fica registrada.

## Segurança
- A chave em `config.js` é a **pública** do Supabase: pode ficar no site. A proteção está nas regras do banco (RLS):
  cada vendedor só lê os próprios lançamentos; só o administrador lança; o financeiro só lê e marca pagamentos.
- **Nunca** coloque a chave `service_role`/secret neste repositório.

## Próximas etapas
E-mails automáticos (resumo individual e relatório ao financeiro), avisos, metas do ano inteiro, importação de planilha.
Mockup de referência: https://claude.ai/artifact/XnD8jzN9vazLhJgUNtsA1m
