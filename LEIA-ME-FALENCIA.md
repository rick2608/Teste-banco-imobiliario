# Correção de falência e avanço de turno — Banco Imobiliário

## O que foi corrigido

- A falência agora passa por uma única função (`eliminatePlayer`), usada tanto para dívidas de aluguel quanto para pagamentos automáticos de impostos/cartas.
- Quando alguém falir, suas propriedades restantes voltam ao banco, o jogador é marcado como eliminado e a posição/construções deixam de bloquear o tabuleiro.
- O turno ignora participantes eliminados e continua com o próximo jogador ativo.
- O avanço de turno tem limite de segurança para não deixar a partida presa em um laço caso o estado esteja inconsistente.
- Se restar apenas um jogador ativo, ele é declarado vencedor e a partida é encerrada. Com três ou mais participantes, os demais continuam jogando.
- Dívidas em aberto não permitem que o turno avance antes de serem resolvidas.

## Como atualizar na Vercel

1. No GitHub, abra o repositório `Teste-banco-imobiliario`.
2. Substitua o `index.html` pelo arquivo `index.html` deste pacote.
3. **Mantenha** a pasta `api/` e o arquivo `api/supabase-config.js` que já estão no repositório.
4. Não altere as variáveis de ambiente existentes na Vercel.
5. Faça Commit Changes na branch `main` e aguarde o deploy ficar `Ready`.
6. Teste uma partida com pelo menos 3 jogadores, provocando uma falência por aluguel e outra por carta/imposto.

## Banco de dados

Esta correção altera a lógica do jogo no HTML/JavaScript. Não exige uma nova migração SQL nem alteração das variáveis da Vercel.

## Regra para partidas com dois jogadores

Quando um dos dois jogadores falir, sobra apenas um participante ativo. Nesse caso o sobrevivente vence, então a partida termina corretamente. Com três ou mais jogadores, a partida continua com o próximo participante que ainda não faliu.
