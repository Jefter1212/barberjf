# BarberJF — MVP de gestão para barbearias de Juiz de Fora

Sistema enxuto: **cliente → horário → confirmação no WhatsApp → atendimento → pagamento → cobrança**.
Sem menu escondido, sem treinamento: 6 telas, tudo em 1 clique.

## Arquivos

| Arquivo | O que é |
|---|---|
| `index.html` | Front-end completo (HTML/CSS/JS puro, 1 arquivo), **ligado na API** por `fetch`: login por token, agenda, clientes, pagamentos e lembretes. |
| `schema.sql` | Banco inicial PostgreSQL: tabelas, índices, triggers de lembrete e view do painel. |
| `backend/` | **API Node/Express** com as 13 rotas, autenticação por token e PostgreSQL (ver `backend/README.md`). |
| `worker-lembretes.js` | Versão standalone do envio em lote (referência). A de produção é `backend/src/worker.js`. |
| `render.yaml` · `backend/Dockerfile` · `.dockerignore` | Deploy no Render com Docker (contexto na raiz). |
| `DEPLOY.md` | Passo a passo: Neon → Render → conta real → domínio → WhatsApp. |
| `anuncio-barberjf-jf.mp4` | Anúncio 9:16, 15s, com legendas em português. |
| `anuncio-jf.md` | Textos de campanha para Juiz de Fora. |

## 1. Rodar (front + API juntos)

```bash
cd backend && npm install
cp .env.example .env            # DATABASE_URL + JWT_SECRET
psql -d barberjf -f ../schema.sql
npm run seed                    # cria a barbearia demo
npm start                       # http://localhost:3000 já serve o index.html
```

Abra **http://localhost:3000** e entre com `demo@barberjf.com` / `demo1234`.
A tela de Config mostra o endereço da API em uso.

Abrindo o `index.html` direto do disco (`file://`) ou de outro host estático, informe o
endereço da API em **Servidor da API** na tela de login (ex.: `http://localhost:3000`) —
ele fica salvo no navegador.

Telas:
- **Painel** — 4 números do dia (horários, confirmados, recebido, a receber) + o que precisa de atenção.
- **Agenda** — um dia por vez; ao agendar, os horários livres vêm da API (`/api/agenda?duracao=`), então não existe choque de horário.
- **Clientes** — busca no servidor, visitas, último atendimento, total pago e valor em aberto.
- **Pagamentos** — pendentes x pagos, receber em 1 clique (Pix/Dinheiro/Cartão), cobrar no WhatsApp.
- **Lembretes** — fila do banco (D-1 / 2h antes / D+1) com o texto pronto; botão envia pela API ou abre o WhatsApp no modo manual.
- **Config** — dados da barbearia, serviços, barbeiros e "sair".

### Sessão e erros tratados

| Situação | O que a tela faz |
|---|---|
| Sem token / token expirado | mostra o login; se a API devolver 401 no meio do uso, volta ao login com "Sua sessão expirou. Entre novamente." |
| 401 no login | "Email ou senha incorretos." (não confunde com sessão expirada) |
| **409 `horario_ocupado`** | mantém o modal aberto, avisa que o horário foi ocupado, limpa a hora e recarrega os horários livres |
| 409 `telefone_ja_cadastrado` | mensagem no próprio formulário de cliente |
| Token guardado | `localStorage` (`barberjf.token` + `barberjf.sessao`); expira junto com o `exp` do JWT |
| API fora do ar | tela "Sem conexão com o servidor" com botão **Tentar de novo** |
| 400 `horario_passado` | mesma faixa de erro do modal, com os horários atualizados |
| fim do expediente | ao abrir "Novo agendamento" sem encaixe hoje, a data já vem em amanhã |

O `barbershop_id` nunca é enviado pelo front — vem do token no servidor.

## 2. Publicar (Render + Neon)

Guia completo em **`DEPLOY.md`**: banco no Neon, Blueprint no Render, variáveis, criação da
conta real (`npm run criar-barbearia` — nunca `npm run seed`), domínio, WhatsApp e diagnóstico.

## 3. Banco

```bash
createdb barberjf && psql -d barberjf -f schema.sql
```
Tabelas: `barbershops`, `usuarios`, `barbeiros`, `servicos`, `clientes`, `agendamentos`,
`pagamentos`, `lembretes`, `mensagens`. Multi-tenant por `barbershop_id` (1 coluna em toda query).

Já vem com:
- `trg_ag_lembretes`: ao criar agendamento, enfileira confirmação (D-1 10:00), lembrete (2h antes) e cobrança (D+1 09:00) — idempotente por `unique (agendamento_id, tipo)`.
- `trg_ag_cancel`: cancelou/faltou/atendeu → lembretes pendentes viram `cancelado`.
- `v_painel_dia`: os números do painel em uma query.

## 4. API — implementada em `backend/`

```bash
cd backend && npm install
cp .env.example .env          # DATABASE_URL + JWT_SECRET
npm run seed                  # demo@barberjf.com / demo1234
npm start                     # http://localhost:3000
npm test                      # 49 verificações da API
npm run test:front            # 41 verificações do front em DOM headless (npm i -D jsdom)
```

Rotas: `POST /api/login`, `GET /api/painel`, `GET /api/agenda`, `POST /api/agendamentos`,
`PATCH /api/agendamentos/:id`, `GET|POST /api/clientes`, `PATCH /api/clientes/:id`,
`GET /api/pagamentos`, `POST /api/pagamentos/:agendamentoId/receber`,
`GET /api/lembretes`, `POST /api/lembretes/:id/enviar`, `GET|POST /api/webhooks/whatsapp`,
`GET /api/health`.

Autenticação: JWT HS256 (crypto nativo, 30 dias) + senha em scrypt.
A barbearia vem **sempre** do token; mandar `barbershop_id` no body/query é recusado com 400.
Detalhes, exemplos de curl e decisões estão em `backend/README.md`.

## 5. WhatsApp automático

1. Conta no WhatsApp Cloud API (Meta) + número verificado.
2. Templates de **utilidade** aprovados (D-1, lembrete do dia, cobrança) — aprovam em ~1 dia.
3. `export DATABASE_URL=... WA_TOKEN=... WA_PHONE_ID=...` e agende `*/5 * * * * node worker-lembretes.js`.
4. Webhook grava respostas em `mensagens`; "SIM" muda o agendamento para `confirmado`.

Custo de mensagem de utilidade no Brasil: centavos por mensagem — cabe em plano de R$ 49–79/mês.
Sem API conectada, o sistema continua funcionando: o botão abre o WhatsApp Web com o texto pronto (é o modo "manual" do front).

## 6. O que ficou de fora do MVP (e por quê)

Fila de espera, comissão de barbeiro, estoque, cupom, app do cliente, pagamento online, relatórios.
Nada disso é necessário para o barbeiro parar de perder horário — e cada item custa adoção.

## 7. Próximos passos sugeridos

1. ~~Back-end Express com as rotas~~ → feito em `backend/`.
2. Deploy: Render/Railway (API) + Neon (Postgres) + `index.html` em qualquer host estático.
3. Piloto com 3 barbearias em JF por 30 dias grátis, medindo faltas antes/depois.
4. Só então cobrar: R$ 59/mês, sem fidelidade.
