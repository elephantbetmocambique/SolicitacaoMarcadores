# Solicitação de Marcadores

Aplicação web para controlar a entrega de marcadores a agentes de vendas.
Gratuita: Supabase (base de dados e login) + GitHub Pages (alojamento).

## Ficheiros

| Ficheiro | Para que serve |
|---|---|
| `schema.sql` | Cria a base de dados no Supabase (3 tabelas, regras de segurança e funções) |
| `index.html` | A aplicação completa (único ficheiro, sem instalação) |
| `README.md` | Este guia |

## Regras principais

- Dois perfis: **administrador** e **assistente**.
- Quantidade por predefinição: **1**.
- Só pode haver nova entrega **60 dias** depois da última (validado no servidor).
- Só o **administrador** altera a data de uma entrega.
- Entregas nunca se apagam: anulam-se (com motivo) e deixam de contar para os 60 dias.

---

## Instalação (cerca de 30 minutos)

### 1. Criar o projecto Supabase
1. Em supabase.com crie uma conta gratuita e um **New project** (guarde a palavra-passe da base de dados).
2. Escolha a região mais próxima (por exemplo, Europa ou África do Sul, se disponível).

### 2. Criar a base de dados
1. No Supabase abra **SQL Editor → New query**.
2. Cole todo o conteúdo de `schema.sql` e clique em **Run**.
3. Deve aparecer "Success". Se aparecer erro, envie-me a mensagem.

### 3. Desactivar o registo público
**Authentication → Sign In / Providers** (ou *Settings*) → desligue **Allow new users to sign up**.
Assim só quem você criar consegue entrar.

### 4. Criar o primeiro administrador
1. **Authentication → Users → Add user → Create new user**.
2. Escreva email e palavra-passe e marque **Auto Confirm User**.
3. No **SQL Editor** execute (com o seu email):

```sql
update public.perfis
   set papel = 'admin', nome = 'O seu nome'
 where id = (select id from auth.users where email = 'o-seu-email@exemplo.com');
```

### 5. Ligar a aplicação ao Supabase
1. **Project Settings → API**: copie a **Project URL** e a chave **anon public**.
2. Abra `index.html` num editor de texto e substitua, no topo do script:

```js
const SUPABASE_URL = 'https://SEU-PROJECTO.supabase.co';
const SUPABASE_ANON_KEY = 'SUA-CHAVE-ANON';
```

Use **apenas** a chave `anon`. Nunca use a `service_role`.

### 6. Publicar no GitHub Pages
1. Crie um repositório no GitHub (por exemplo, `marcadores`). Para o GitHub Pages gratuito, o repositório deve ser **público**. Não há segredos no código: a chave `anon` é pública por desenho e a protecção está nas regras da base de dados.
2. **Add file → Upload files** e carregue `index.html`, `schema.sql` e `README.md`. Clique em **Commit changes**.
3. **Settings → Pages → Source: Deploy from a branch → Branch: main / (root) → Save**.
4. Ao fim de 1 a 2 minutos o endereço aparece em Pages (`https://SEU-UTILIZADOR.github.io/marcadores/`).

> Se preferir um repositório privado, o **Cloudflare Pages** e o **Netlify** também são gratuitos e aceitam repositórios privados.

### 7. Carregar os agentes
1. No Excel, exporte a lista actual com as colunas **IDAgente, NomeAgente, Area**. A coluna *Supervisor* da lista SharePoint passa a ser *Area* (a app também aceita o cabeçalho `Supervisor`).
2. Antes de importar, confirme que os nomes das áreas estão escritos sempre da mesma forma (por exemplo, "Matola 01", nunca "Matola 1").
3. Na app, entre como administrador: **Agentes → Importar CSV**. O ficheiro pode ser "CSV" ou "CSV UTF-8" (com `,` ou `;`).
4. Reveja a pré-visualização (erros, áreas novas, áreas parecidas) e confirme.

Para novos agentes no futuro, repita a importação: IDs existentes são actualizados e os novos são acrescentados.

### 8. Criar os restantes utilizadores
**Authentication → Users → Add user** (com *Auto Confirm User*). Aparecem na app, no separador **Utilizadores**, como assistentes. O administrador pode alterar o nome, o papel e o estado.

---

## Lista de verificação antes de usar com dados reais

- [ ] Entrar como assistente e registar uma entrega (quantidade 1 por defeito).
- [ ] Repetir para o mesmo agente: deve aparecer "Bloqueado: Última entrega em … Próxima entrega disponível em: …" com o botão desactivado.
- [ ] Assistente não vê o selector de data nem os botões Editar/Anular.
- [ ] Administrador altera a data de uma entrega no Histórico e a alteração fica registada.
- [ ] No SQL Editor, correr os testes do fim de `schema.sql` (incluem a tentativa de inserir directamente em `entregas`, que tem de falhar).

## Manutenção

- **Pausa do plano gratuito:** o Supabase Free pausa o projecto após cerca de 7 dias sem actividade. Use a app pelo menos uma vez por semana. Se pausar, basta clicar em "Restore" no painel.
- **Backups:** o plano gratuito não garante cópias de segurança. Todos os meses, em **Table Editor**, exporte `agentes` e `entregas` para CSV e guarde-os.
- **Alterar o intervalo de 60 dias:** é preciso mudar o número 60 em `registar_entrega` (SQL) e a constante `INTERVALO_DIAS` em `index.html`.
- **Alterar o limite de quantidade (1 a 10):** na restrição da tabela `entregas` e nas funções.
- **Palavra-passe esquecida:** Authentication → Users → o utilizador → **Send password recovery** ou defina uma nova.
- **Actualizar a app:** edite `index.html` no GitHub e faça commit; o Pages actualiza sozinho.

## Limitações conhecidas

- Uma entrega anulada por engano não pode ser reposta: registe uma nova entrega com a data correcta (como administrador).
- Os utilizadores são criados no painel do Supabase, e não na app (criá-los na app exigiria expor a chave `service_role`, o que não é seguro).
- A importação aceita apenas CSV (no Excel: Guardar como → CSV).
