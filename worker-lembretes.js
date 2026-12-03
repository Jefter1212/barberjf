// worker-lembretes.js
// Envia a fila da tabela `lembretes` via WhatsApp Cloud API (Meta).
// Rodar a cada 5 min: */5 * * * * node worker-lembretes.js
// Dependências: npm i pg
//
// Variáveis de ambiente:
//   DATABASE_URL, WA_TOKEN, WA_PHONE_ID
//
// Regra do MVP: 1 tentativa por lembrete, status vira 'enviado' ou 'erro'.
// Se o cliente responder, o webhook da Meta grava em `mensagens` (direcao='entrada')
// e a resposta "SIM" atualiza agendamentos.status = 'confirmado'.

import pg from 'pg';

const { Client } = pg;
const db = new Client({ connectionString: process.env.DATABASE_URL });

const texto = {
  confirmacao: (c, a, s) =>
    `Olá ${c.nome}! Aqui é ${s.barbearia}. Seu ${s.nome} está marcado para ` +
    `${a.inicio.toLocaleDateString('pt-BR')} às ${a.inicio.toLocaleTimeString('pt-BR', { hour: '2-digit', minute: '2-digit' })}. ` +
    `Confirma pra mim? Responda SIM 👍`,
  lembrete_dia: (c, a, s) =>
    `Fala ${c.nome}! Seu ${s.nome} é hoje às ` +
    `${a.inicio.toLocaleTimeString('pt-BR', { hour: '2-digit', minute: '2-digit' })} na ${s.barbearia}. Te espero lá! ✂`,
  cobranca: (c, a, s) =>
    `Oi ${c.nome}, tudo bem? Passando pra fechar o ${s.nome} de ` +
    `${a.inicio.toLocaleDateString('pt-BR')} (R$ ${(a.preco_centavos / 100).toFixed(2).replace('.', ',')}). ` +
    `Pode ser Pix: ${s.pix_key || 'me chama que eu passo a chave'}. Obrigado!`
};

async function enviar(para, corpo) {
  const r = await fetch(`https://graph.facebook.com/v21.0/${process.env.WA_PHONE_ID}/messages`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${process.env.WA_TOKEN}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({
      messaging_product: 'whatsapp',
      to: para,
      type: 'text',
      text: { preview_url: false, body: corpo }
    })
  });
  const json = await r.json();
  if (!r.ok) throw new Error(JSON.stringify(json?.error?.message || json));
  return json.messages?.[0]?.id; // wamid
}

async function main() {
  await db.connect();

  // Cobrança só sai se o agendamento foi atendido e segue sem pagamento.
  const { rows } = await db.query(`
    select l.id, l.tipo, l.barbershop_id,
           c.nome as cliente, c.telefone as fone,
           a.inicio, a.preco_centavos,
           s.nome as servico, b.nome as barbearia, b.pix_key
      from lembretes l
      join agendamentos a on a.id = l.agendamento_id
      join clientes c     on c.id = l.cliente_id
      join servicos s     on s.id = a.servico_id
      join barbershops b  on b.id = l.barbershop_id
      left join pagamentos p on p.agendamento_id = a.id and p.status = 'pago'
     where l.status = 'fila'
       and l.agendado_para <= now()
       and a.status not in ('cancelado', 'faltou')
       and c.aceita_lembrete = true
       and (l.tipo <> 'cobranca' or (a.status = 'atendido' and p.id is null))
     order by l.agendado_para
     limit 40`);

  let ok = 0, err = 0;
  for (const l of rows) {
    const corpo = texto[l.tipo]({ nome: l.cliente }, l, {
      nome: l.servico, barbearia: l.barbearia, pix_key: l.pix_key
    });
    try {
      const wamid = await enviar(l.fone, corpo);
      await db.query(`update lembretes set status='enviado', enviado_em=now() where id=$1`, [l.id]);
      await db.query(
        `insert into mensagens (barbershop_id, cliente_id, telefone, direcao, corpo, provider_id)
         values ($1,(select cliente_id from lembretes where id=$2),$3,'saida',$4,$5)`,
        [l.barbershop_id, l.id, l.fone, corpo, wamid || null]
      );
      ok++;
    } catch (e) {
      await db.query(`update lembretes set status='erro', erro=$2 where id=$1`, [l.id, String(e.message).slice(0, 400)]);
      err++;
    }
    console.log(`${l.tipo} → ${l.cliente} (${l.fone}) ${err && !ok ? 'falhou' : 'ok'}`);
  }
  console.log(`fila: ${rows.length} | enviados: ${ok} | erros: ${err}`);
  await db.end();
}

main().catch(e => { console.error(e); process.exit(1); });
