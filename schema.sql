-- ============================================================
-- BarberJF - MVP barbearias de Juiz de Fora
-- Banco inicial (PostgreSQL 14+). Rodar: psql -f schema.sql
-- Regra de ouro do MVP: 1 barbearia = 1 barbershop_id em tudo.
-- ============================================================

create extension if not exists "pgcrypto";

-- ---------- BORBOLETA / BORBOLETA ----------
create table if not exists barbershops (
  id            uuid primary key default gen_random_uuid(),
  nome          text not null,
  slug          text unique not null,
  whatsapp      text not null,              -- E.164 sem "+": 5532999999999
  pix_key       text,
  plano         text not null default 'mvp',
  criado_em     timestamptz not null default now()
);

-- Login simples: 1 dono por barbearia (MVP). Senha = bcrypt/argon2 hash.
create table if not exists usuarios (
  id            uuid primary key default gen_random_uuid(),
  barbershop_id uuid not null references barbershops(id) on delete cascade,
  nome          text not null,
  email         text unique not null,
  senha_hash    text not null,
  papel         text not null default 'dono' check (papel in ('dono','barbeiro')),
  criado_em     timestamptz not null default now()
);

create table if not exists barbeiros (
  id            uuid primary key default gen_random_uuid(),
  barbershop_id uuid not null references barbershops(id) on delete cascade,
  nome          text not null,
  ativo         boolean not null default true
);

create table if not exists servicos (
  id            uuid primary key default gen_random_uuid(),
  barbershop_id uuid not null references barbershops(id) on delete cascade,
  nome          text not null,
  preco_centavos integer not null check (preco_centavos >= 0),
  duracao_min   integer not null default 30 check (duracao_min between 5 and 480),
  ativo         boolean not null default true
);

create table if not exists clientes (
  id            uuid primary key default gen_random_uuid(),
  barbershop_id uuid not null references barbershops(id) on delete cascade,
  nome          text not null,
  telefone      text not null,              -- 5532999999999
  email         text,
  obs           text,
  aceita_lembrete boolean not null default true,
  criado_em     timestamptz not null default now(),
  unique (barbershop_id, telefone)
);

create type status_agendamento as enum ('agendado','confirmado','atendido','faltou','cancelado');

create table if not exists agendamentos (
  id            uuid primary key default gen_random_uuid(),
  barbershop_id uuid not null references barbershops(id) on delete cascade,
  cliente_id    uuid not null references clientes(id) on delete restrict,
  barbeiro_id   uuid references barbeiros(id) on delete set null,
  servico_id    uuid not null references servicos(id) on delete restrict,
  inicio        timestamptz not null,
  duracao_min   integer not null,
  preco_centavos integer not null,
  status        status_agendamento not null default 'agendado',
  obs           text,
  criado_em     timestamptz not null default now(),
  atualizado_em timestamptz not null default now()
);

create index if not exists idx_ag_data on agendamentos (barbershop_id, inicio);
create index if not exists idx_ag_cliente on agendamentos (cliente_id, inicio desc);

-- ---------- PAGAMENTOS ----------
create table if not exists pagamentos (
  id            uuid primary key default gen_random_uuid(),
  barbershop_id uuid not null references barbershops(id) on delete cascade,
  agendamento_id uuid references agendamentos(id) on delete set null,
  cliente_id    uuid not null references clientes(id) on delete restrict,
  valor_centavos integer not null check (valor_centavos >= 0),
  forma         text check (forma in ('pix','dinheiro','cartao','outro')),
  status        text not null default 'pendente' check (status in ('pendente','pago','cancelado')),
  pago_em       timestamptz,
  criado_em     timestamptz not null default now()
);

create index if not exists idx_pag_status on pagamentos (barbershop_id, status, criado_em desc);

-- ---------- LEMBRETES / WHATSAPP ----------
-- tipo: 'confirmacao' (D-1), 'lembrete_dia' (2h antes), 'cobranca' (D+1 se não pagou)
create table if not exists lembretes (
  id            uuid primary key default gen_random_uuid(),
  barbershop_id uuid not null references barbershops(id) on delete cascade,
  agendamento_id uuid references agendamentos(id) on delete cascade,
  cliente_id    uuid not null references clientes(id) on delete cascade,
  tipo          text not null check (tipo in ('confirmacao','lembrete_dia','cobranca')),
  agendado_para timestamptz not null,
  status        text not null default 'fila'
                check (status in ('fila','enviado','erro','cancelado')),
  enviado_em    timestamptz,
  erro          text,
  criado_em     timestamptz not null default now(),
  -- 1 lembrete de cada tipo por agendamento (idempotência do cron)
  unique (agendamento_id, tipo)
);

create index if not exists idx_lem_fila on lembretes (status, agendado_para);

-- Log bruto de mensagens (auditoria + custo da API do WhatsApp)
create table if not exists mensagens (
  id            uuid primary key default gen_random_uuid(),
  barbershop_id uuid not null references barbershops(id) on delete cascade,
  cliente_id    uuid references clientes(id) on delete set null,
  telefone      text not null,
  direcao       text not null check (direcao in ('saida','entrada')),
  corpo         text,
  provider_id   text,                       -- wamid
  criado_em     timestamptz not null default now()
);

-- ---------- TRIGGERS ----------
create or replace function set_atualizado_em() returns trigger as $$
begin new.atualizado_em = now(); return new; end $$ language plpgsql;

drop trigger if exists trg_ag_upd on agendamentos;
create trigger trg_ag_upd before update on agendamentos
for each row execute function set_atualizado_em();

-- Ao criar agendamento, já enfileira a confirmação de D-1 (10:00) e a cobrança (D+1 9:00)
create or replace function fn_enfileirar_lembretes() returns trigger as $$
begin
  insert into lembretes (barbershop_id, agendamento_id, cliente_id, tipo, agendado_para)
  values (new.barbershop_id, new.id, new.cliente_id, 'confirmacao',
          (new.inicio::date - 1) + time '10:00')
  on conflict do nothing;

  insert into lembretes (barbershop_id, agendamento_id, cliente_id, tipo, agendado_para)
  values (new.barbershop_id, new.id, new.cliente_id, 'lembrete_dia', new.inicio - interval '2 hours')
  on conflict do nothing;

  insert into lembretes (barbershop_id, agendamento_id, cliente_id, tipo, agendado_para)
  values (new.barbershop_id, new.id, new.cliente_id, 'cobranca',
          (new.inicio::date + 1) + time '09:00')
  on conflict do nothing;
  return new;
end $$ language plpgsql;

drop trigger if exists trg_ag_lembretes on agendamentos;
create trigger trg_ag_lembretes after insert on agendamentos
for each row execute function fn_enfileirar_lembretes();

-- Cancelou/atendeu? Cancela lembretes pendentes.
create or replace function fn_cancelar_lembretes() returns trigger as $$
begin
  if new.status in ('cancelado','faltou','atendido') and old.status <> new.status then
    update lembretes set status = 'cancelado'
     where agendamento_id = new.id and status = 'fila' and tipo <> 'cobranca';
  end if;
  return new;
end $$ language plpgsql;

drop trigger if exists trg_ag_cancel on agendamentos;
create trigger trg_ag_cancel after update on agendamentos
for each row execute function fn_cancelar_lembretes();

-- ---------- VISÕES DO PAINEL ----------
create or replace view v_painel_dia as
select a.barbershop_id,
       count(*) filter (where a.status in ('agendado','confirmado','atendido')) as agendamentos,
       count(*) filter (where a.status = 'confirmado')                        as confirmados,
       count(*) filter (where a.status = 'faltou')                            as faltas,
       coalesce(sum(a.preco_centavos) filter (where p.status = 'pago'), 0)     as recebido_centavos,
       coalesce(sum(a.preco_centavos) filter (where a.status = 'atendido'
              and p.status is distinct from 'pago'), 0)                        as a_receber_centavos
from agendamentos a
left join pagamentos p on p.agendamento_id = a.id
where a.inicio::date = current_date
group by a.barbershop_id;

-- ---------- SEED (1 barbearia exemplo, troque os dados) ----------
insert into barbershops (nome, slug, whatsapp, pix_key)
values ('Barbearia do Rafa', 'barbearia-do-rafa', '5532999999999', 'rafa@pix')
on conflict (slug) do nothing;
