# Banco Imobiliário Online — tela de conta, histórico e retomada

Esta atualização deixa a página inicial mais organizada e adiciona um painel individual de conta.

## O que mudou

- Tela inicial redesenhada, responsiva, com identidade visual verde/dourada.
- Painel da conta com e-mail, número de partidas, vitórias e partidas em andamento.
- Histórico de partidas concluídas, com resultado, data, saldo final e quantidade de propriedades.
- Histórico associado ao ID único da conta autenticada do Supabase. O e-mail identifica a conta, mas a chave interna é `auth.users.id`.
- Partidas online em andamento continuam salvas na tabela `rooms` e podem ser retomadas depois de recarregar ou reabrir o site.
- Se a conta tiver exatamente uma sala ativa, ela será retomada automaticamente. Se tiver várias, o painel mostrará um botão **Continuar** em cada uma.
- Ao finalizar uma partida, o banco arquiva os dados individuais dos participantes no histórico.

## 1. Atualizar o Supabase

No Supabase, abra **SQL Editor → New query** e execute todo o conteúdo de:

`migration_historico_retomada.sql`

Essa é uma migração incremental. **Não é necessário executar novamente `supabase_setup.sql`** se o banco inicial já foi criado. A migração cria a tabela de histórico individual, a função de listar salas ativas e o gatilho que arquiva cada participante quando uma partida termina.

## 2. Atualizar o GitHub

No repositório ligado à Vercel:

1. Substitua o `index.html` da raiz pelo `index.html` deste pacote.
2. Confirme que existe `api/supabase-config.js` na raiz do repositório. Se já existir igual, pode manter; se não, copie a pasta `api` incluída no pacote.
3. Não apague o arquivo `supabase_setup.sql` que já existe no repositório.
4. Faça Commit na branch `main`.

Estrutura esperada:

```text
Teste-banco-imobiliario/
├── index.html
├── api/
│   └── supabase-config.js
└── supabase_setup.sql   (pode continuar no repositório)
```

## 3. Vercel

As variáveis existentes devem continuar com estes nomes e ambiente Production:

- `SUPABASE_URL`
- `SUPABASE_PUBLISHABLE_KEY` (ou `SUPABASE_ANON_KEY` se o projeto usa a chave anon antiga)

Depois do commit, aguarde o deployment automático ficar **Ready**.

## 4. Testar

1. Entre usando a mesma conta Google/e-mail que usa no jogo.
2. Crie uma sala online, entre com outro jogador e inicie a partida.
3. Faça uma jogada e aguarde a sincronização.
4. Atualize a página. Se essa for a única partida ativa da conta, ela deve abrir automaticamente. Se houver mais de uma, clique em **Continuar** no painel.
5. Quando uma partida terminar, volte à página inicial. Ela deverá aparecer no histórico de todos os participantes.

## Observações

- A retomada e o histórico são para partidas **online** salvas no Supabase. O modo de teste offline contra bots não é sincronizado à conta.
- Use sempre a mesma conta Supabase. O histórico é vinculado ao ID permanente da conta e não depende do dispositivo ou do texto do e-mail.
- Cada ação do jogo já envia o estado atualizado para o Supabase. A atualização também tenta salvar quando a aba vai para segundo plano ou é fechada, mas, como em qualquer site, um fechamento abrupto exatamente durante uma conexão pode impedir a última solicitação de terminar.
- A chave Publishable/anon é pública por desenho. Nunca coloque `service_role`, chaves secretas ou o Client Secret do Google no HTML.
- Partidas offline contra bots também são salvas no armazenamento local do navegador e exibem a opção **Continuar** após recarregar; esse salvamento offline não é sincronizado entre dispositivos nem incluído no histórico da conta.

## 5. Decisão de aluguel não pago (jogadores e bots)

Esta atualização também altera a negociação quando alguém não consegue pagar um aluguel:

- **Jogador humano:** somente a conta do próprio devedor recebe os botões de decisão. Ele pode vender cada propriedade ao banco pelo valor de hipoteca indicado (com reembolso de metade do custo das construções) ou transferir uma propriedade diretamente ao credor como acordo integral para quitar aquele aluguel. Se vender uma propriedade e ainda faltar dinheiro, pode escolher outra.
- **Demais jogadores:** veem uma mensagem de espera e não podem decidir pelo devedor.
- **Bots no modo de teste:** escolhem automaticamente. Primeiro tentam vender ao banco o menor patrimônio que seja suficiente para pagar. Se o valor total de venda de todos os imóveis não cobrir a dívida, entregam o imóvel mais barato ao credor como acordo. Se não tiverem bens, declaram falência.
- **Sem propriedades:** o jogador humano pode confirmar a falência; o bot processa essa situação automaticamente.

Não é necessária uma nova migração SQL para esse recurso: o objeto `debt` e as decisões continuam fazendo parte do estado JSON da partida, armazenado em `rooms.state` pelo mecanismo de salvamento já configurado.

Depois de substituir o `index.html` no GitHub, a Vercel deve publicar automaticamente. Teste primeiro com bots e depois em uma sala online com duas contas.
