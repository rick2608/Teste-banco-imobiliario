# Banco Imobiliário Online — configuração na Vercel + Supabase

Este pacote adapta o jogo para buscar a configuração pública do Supabase através de uma Vercel Function. Assim, a URL e a chave pública ficam cadastradas nas variáveis de ambiente da Vercel, em vez de serem escritas diretamente no `index.html`.

## Arquivos

- `index.html`: jogo, autenticação por e-mail/Google e interface.
- `api/supabase-config.js`: função da Vercel que entrega ao navegador somente a URL e a chave pública do Supabase.
- `supabase_setup.sql`: script para criação das tabelas, políticas e funções no Supabase (execute no SQL Editor do Supabase, não na Vercel).

## 1. Atualizar o GitHub

No repositório conectado à Vercel:

1. Substitua o `index.html` atual pelo `index.html` deste pacote.
2. Crie uma pasta chamada `api` na raiz do repositório.
3. Dentro dela, envie `supabase-config.js`.
4. Mantenha `index.html` na raiz do repositório. Não coloque o projeto dentro de uma subpasta.
5. Faça commit na branch `main`.

A estrutura deve ficar assim:

```text
Teste-banco-imobiliario/
├── index.html
├── api/
│   └── supabase-config.js
└── supabase_setup.sql
```

## 2. Cadastrar as variáveis na Vercel

1. Abra o projeto na Vercel.
2. Entre em **Settings → Environment Variables**.
3. Crie a variável abaixo:

| Name | Value |
|---|---|
| `SUPABASE_URL` | Project URL do Supabase |
| `SUPABASE_PUBLISHABLE_KEY` | Chave pública `sb_publishable_...` do Supabase |

Se seu projeto ainda usa a chave pública legada `anon` (`eyJ...`), você pode cadastrá-la com o nome `SUPABASE_ANON_KEY` em vez de `SUPABASE_PUBLISHABLE_KEY`. Use uma dessas duas opções de chave, não uma chave `service_role` ou `secret`.

4. Marque **Production**. Marque também **Preview** se quiser testar deployments de preview.
5. Salve as variáveis.
6. Vá a **Deployments** e faça um novo deploy (ou aguarde o deploy automático do commit do GitHub).

A Vercel Functions lê as variáveis em tempo de execução. A função `/api/supabase-config` disponibiliza no navegador apenas a configuração pública que o Supabase espera que seja usada em aplicações web. Não coloque `service_role`, `secret`, senha do banco ou Client Secret do Google nessas variáveis.

## 3. Conferir a configuração

Depois do deploy, abra no navegador:

`https://SEU-DOMINIO.vercel.app/api/supabase-config`

A resposta deve ser um JSON com os campos `supabaseUrl` e `supabaseKey`. A chave será visível porque é uma chave pública do Supabase; isso é esperado. Se aparecer uma mensagem dizendo que as variáveis precisam ser configuradas, confira os nomes e se estão habilitadas para Production e faça novo deploy.

Depois abra a página principal do jogo. O status deve indicar que o banco de dados foi conectado.

## 4. Google OAuth no Supabase

A configuração OAuth continua no Supabase/Google Cloud:

- O Google Client ID e Client Secret ficam em **Supabase → Authentication → Providers → Google**.
- O Client Secret do Google fica somente no Supabase; não o coloque no HTML nem nas variáveis expostas pela função acima.
- Em **Supabase → Authentication → URL Configuration**, confirme que o Site URL e Redirect URLs incluem o domínio final da Vercel.
- Em **Google Cloud → OAuth Client**, o Authorized JavaScript origin deve incluir o domínio da Vercel e o Authorized redirect URI deve ser exatamente o callback informado pelo Supabase.

## 5. Configuração de build da Vercel

O projeto é HTML estático com uma Vercel Function. Use:

- Framework Preset: `Other`
- Root Directory: `./`
- Build Command: vazio
- Output Directory: `.`
- Install Command: padrão ou vazio; não use `npm.cmd install`.

A pasta `api` é detectada pela Vercel para criar a função Node.js. Não é necessário adicionar dependências npm.

## 6. Segurança e limites

A URL e a chave publishable/anon do Supabase são valores públicos por desenho. A proteção dos dados depende das políticas RLS e das funções SQL. Nunca exponha uma chave `service_role` ou `secret`. A configuração desta função não substitui a validação de jogadas no servidor: antes de torneios ou prêmios, a lógica de jogo precisa ser validada no backend para reduzir trapaças.
