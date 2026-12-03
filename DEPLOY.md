# Deploy — Render + Neon (passo a passo)

Objetivo: sair do `localhost` e ter `https://app.suabarbearia.com.br` no ar, com HTTPS,
banco gerenciado e deploy automático a cada `git push`.

```
celular do barbeiro → https → API (Render, Docker) → PostgreSQL (Neon)
                                   ↳ serve o index.html
                                   ↳ cron: worker de lembretes → WhatsApp Cloud API
```

**Custo:** Render free + Neon free funcionam para testar. Para barbearia de verdade, um
plano pago de web service (o free hiberna). Números exatos mudam — confira no site deles.

---

## 0. Antes de começar

Você precisa de:

- [ ] conta no **GitHub** (repositório com este projeto)
- [ ] conta no **Render** (login com GitHub)
- [ ] conta no **Neon** (login com GitHub)
- [ ] 15 minutos e o `psql` instalado na sua máquina (ou usar o SQL Editor do Neon)

A raiz do repositório precisa ter exatamente esta cara:

```
index.html          ← front servido pela API
schema.sql
render.yaml         ← Blueprint do Render
backend/
  Dockerfile
  package.json
  src/
  scripts/
  test/
```

Se ainda não subiu:

```bash
cd <pasta do projeto>
git init
git add .
git commit -m "BarberJF: API, front e deploy"
git branch -M main
git remote add origin https://github.com/SEU-USUARIO/barberjf.git
git push -u origin main
```

> O `render.yaml` já exclui mídia e `.env` da imagem (`.dockerignore`). Nunca comite `.env`.

---

## 1. Banco no Neon

1. **Neon → New Project**
   - Name: `barberjf`
   - Region: a mais perto de você (São Paulo / Virginia). **Use a mesma região no Render.**
   - Postgres version: a padrão (16/17).
2. Abra **Connection Details** e copie duas coisas:
   - **Pooled connection** (host com `-pooler`) → é a `DATABASE_URL` da aplicação.
   - **Direct connection** (sem `-pooler`) → use só para aplicar o schema.
   - A string já vem com `?sslmode=require`.
3. Aplique o schema **uma vez**:

```bash
psql "postgresql://USER:SENHA@ep-xxxx.sa-east-1.aws.neon.tech/neondb?sslmode=require" -f schema.sql
```

Sem `psql`? Abra o **SQL Editor** do Neon, cole o conteúdo de `schema.sql` e execute.
Deve terminar sem erro e criar as tabelas, triggers e a view `v_painel_dia`.

> Não rode `npm run seed` aqui. O seed é de demonstração (cria a "Barbearia do Rafa" com
> a senha `demo1234`). Em produção a conta é criada no passo 3.

Confira:

```sql
select count(*) from barbershops;   -- 0
select count(*) from servicos;      -- 0
```

---

## 2. Render (Blueprint)

1. **Render → New + → Blueprint** → escolha o repositório.
2. O Render lê o `render.yaml` e mostra 2 serviços:
   - `barberjf-api` (web, Docker) — obrigatório
   - `barberjf-lembretes` (cron) — opcional; apague se seu plano não tiver cron
3. Ele vai pedir os valores marcados como `sync: false` (grupo `barberjf-segredos`):

| Variável | O que colar |
|---|---|
| `DATABASE_URL` | a **pooled connection** do Neon |
| `WA_TOKEN` | deixe **vazio** por enquanto |
| `WA_PHONE_ID` | deixe **vazio** por enquanto |

4. **Apply**. `JWT_SECRET` e `WA_VERIFY_TOKEN` são gerados pelo Render (não invente).
5. Acompanhe o build. Quando ficar **Live**, abra:

```
https://barberjf-api.onrender.com/api/health
→ {"ok":true,"servico":"barberjf-api","hora":"..."}
https://barberjf-api.onrender.com/
→ tela de login do BarberJF
```

Se o health responder, banco, API e front estão conversando.

---

## 3. Criar a barbearia e o dono (produção)

No painel do Render, serviço `barberjf-api` → aba **Shell**:

```bash
npm run criar-barbearia -- \
  --nome "Barbearia do Zé" \
  --email ze@barbearia.com \
  --senha "uma-senha-bem-grande-aqui" \
  --whatsapp "5532999998888" \
  --pix "ze@pix" \
  --barbeiro "Zé"
```

Saída: ids da barbearia, do dono e do barbeiro + aviso para guardar a senha.
O comando cria também 4 serviços padrão (Corte, Corte + Barba, Barba, Sobrancelha) —
ajuste preços depois direto na tabela `servicos` (a tela de edição é a próxima versão).

> Senha com no mínimo 8 caracteres. **Não existe recuperação de senha**: se perder, é
> preciso rodar o comando de novo com outro email ou atualizar `senha_hash` no banco.

---

## 4. Teste de aceite (5 minutos)

- [ ] login com o email/senha do passo 3
- [ ] agenda de amanhã mostra "encaixes livres"
- [ ] criar um agendamento e tentar criar outro no mesmo horário → mensagem de **horário ocupado**
- [ ] "Atendeu" + "Receber" (Pix) → o valor aparece em *Recebido hoje*
- [ ] tela Lembretes mostra a fila com o texto pronto
- [ ] sair e entrar de novo (o token fica no navegador)

---

## 5. Domínio próprio

1. Render → serviço `barberjf-api` → **Settings → Custom Domains** → adicione
   `app.suabarbearia.com.br`.
2. No seu provedor de DNS, crie o `CNAME` que o Render mostrar (alvo
   `barberjf-api.onrender.com`). Propagação: minutos a algumas horas.
3. O HTTPS (certificado) é emitido automaticamente.

---

## 6. WhatsApp Cloud API (quando quiser automático)

1. **Meta for Developers → Create App → Business → WhatsApp**.
2. Pegue o **Phone number ID** e um **token permanente** (System User) e cole no Render:
   `WA_PHONE_ID` e `WA_TOKEN`. Salve — o serviço reinicia sozinho.
3. Em **Configuration → Webhook**:
   - Callback URL: `https://app.suabarbearia.com.br/api/webhooks/whatsapp`
   - Verify token: o valor de `WA_VERIFY_TOKEN` (copie no Render → Environment)
   - Assine o campo `messages`.
4. Crie os **templates de utilidade** (D-1, lembrete do dia, cobrança). Aprovação leva ~1 dia.
5. Enquanto não estiver aprovado, o sistema funciona no **modo manual**: a tela de
   Lembretes abre o WhatsApp Web/celular com o texto pronto e marca como enviado.

> Importante para não ser bloqueado: só envie para quem deu o número para a barbearia
> (`clientes.aceita_lembrete = true`, que é o padrão).

---

## 7. Envio automático (cron)

O `render.yaml` já cria `barberjf-lembretes` rodando `node src/worker.js` a cada 5 minutos:
ele busca a fila vencida, envia pela API e grava o resultado em `mensagens`.

- **Sem plano de cron no Render:** apague esse bloco do `render.yaml`. Nada quebra: o botão
  da tela de Lembretes envia na hora e cancela o pendente.
- Para rodar manualmente (diagnóstico), no Shell: `npm run worker` (ou `DRY=1 npm run worker`
  para ver o que faria, sem enviar).

---

## Variáveis de ambiente

| Variável | Obrigatória | Exemplo / origem | Para que serve |
|---|---|---|---|
| `DATABASE_URL` | **sim** | pooled connection do Neon | conexão com o Postgres |
| `JWT_SECRET` | **sim** | gerado pelo Render (256 bits) | assina o token de login; trocar = todos deslogados |
| `PGSSL` | **sim** com Neon | `true` | TLS obrigatório no banco gerenciado |
| `JWT_DIAS` | não | `30` | validade da sessão em dias |
| `TZ_PADRAO` | sim | `America/Sao_Paulo` | define "hoje" no painel e nos horários livres |
| `TZ_OFFSET` | sim | `-03:00` | converte `data+hora` do front sem ambiguidade |
| `SERVE_FRONT` | não | `true` | API entrega o `index.html` em `/` |
| `FRONT_HTML` | não | `/app/public/index.html` | caminho do front dentro da imagem (já no Dockerfile) |
| `WA_TOKEN` | não | Meta | envia WhatsApp pela Cloud API; vazio = modo manual |
| `WA_PHONE_ID` | não | Meta | id do número no WhatsApp Business |
| `WA_VERIFY_TOKEN` | não | gerado pelo Render | valida o webhook da Meta |
| `WA_VERSAO` | não | `v21.0` | versão da Graph API |
| `PORT` | — | Render define | porta do serviço (não configure) |
| `CORS_ORIGIN` | não | `https://app.suabarbearia.com.br` | só se o front ficar em outro domínio |
| `PG_POOL` | não | `10` | conexões simultâneas no pool |
| `WORKER_LOTE` | não | `40` | quantos lembretes o cron envia por execução |

---

## Custos e limites reais

| Item | O que muda |
|---|---|
| Render **free** | hiberna após ~15 min sem acesso; o primeiro acesso depois leva ~30s. Para barbearia aberta, use plano pago. |
| Render **cron** | não existe no free (por isso o bloco é opcional). |
| Neon **free** | banco pausa por inatividade e "acorda" em ~1s; limite de armazenamento e de horas de compute. |
| Render **Docker** | o build usa `npm install --omit=dev` (o `jsdom` dos testes não vai para produção). |

---

## Diagnóstico

| Sintoma | Causa provável | O que fazer |
|---|---|---|
| Build falha em `COPY index.html` | o arquivo não está na raiz do repo | conferir estrutura do passo 0 |
| Deploy "Live" mas `/api/health` 503 | `DATABASE_URL` errada ou sem `PGSSL=true` | testar com `psql` usando a mesma string |
| Tela de login, mas "Sem conexão" | front servido de outro host | preencher "Servidor da API" no login |
| Login volta 500 | `JWT_SECRET` vazio | conferir Environment no Render |
| "Email ou senha incorretos" sempre | conta não existe nesse banco | rodar o passo 3 (e ver se apontou para o mesmo Neon) |
| Datas/horas deslocadas 3h | `TZ_PADRAO`/`TZ_OFFSET` ausentes | configurar e redeploy |
| Webhook 403 | verify token diferente | copiar de novo do Render para a Meta |
| `too many connections` | várias instâncias + pool grande | baixar `PG_POOL` ou usar a pooled connection |
| Mudança não aparece | push em outra branch | conferir branch do serviço (autoDeploy) |

Para ver o que aconteceu: **Render → Logs** (o log da API mostra `[api] front servido de ...`
e os erros 500 com stack). No Neon, **Monitoring** mostra conexões e queries lentas.

---

## Rotina depois do deploy

```bash
# alteração de código
git add . && git commit -m "ajuste na agenda" && git push    # Render publica sozinho

# alteração de banco (nova coluna, novo índice)
psql "$DATABASE_URL_DIRETA" -f migrations/002-xxx.sql
```

- **Rollback:** Render → Deploys → escolha o deploy anterior → **Redeploy**.
- **Backup:** Neon guarda histórico (PITR) conforme o plano. Confira em *Branches/Backups*
  antes de mexer em produção. Faça um `pg_dump` antes de migração grande.
- **Nunca** rode `seed` nem `drop schema` em produção.
- Se expor o app para clientes reais, trate telefone e nome como dado pessoal (LGPD):
  não compartilhe o banco, não logue conteúdo de mensagens em serviço de terceiros.

---

## Alternativas (se não quiser Render)

- **Railway**: `railway up` com o mesmo Dockerfile; banco no próprio Railway.
- **Fly.io**: `fly launch` (lê o Dockerfile) + Neon.
- **VPS (Hetzner/DigitalOcean)**: `docker run -d -p 80:3000 --env-file .env` atrás de
  Caddy/Nginx para o HTTPS. Você passa a cuidar de backup e atualização.

O `Dockerfile` é o mesmo em todos: contexto na raiz, imagem só com `src`, `scripts`,
`node_modules` de produção e o `index.html`.
