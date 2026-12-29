-- =====================================================================
--  SOLICITAÇÃO DE MARCADORES — Esquema Supabase (plano gratuito)
--  Executar UMA vez no Supabase: SQL Editor > New query > colar > Run
--
--  3 tabelas: perfis, agentes, entregas
--  2 papéis : admin, assistente
--  Regra    : intervalo mínimo de 60 dias entre entregas (no servidor)
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. TABELAS
-- ---------------------------------------------------------------------

-- Perfis: um por utilizador criado em Authentication > Users
create table if not exists public.perfis (
  id        uuid primary key references auth.users(id) on delete cascade,
  nome      text not null default '',
  papel     text not null default 'assistente' check (papel in ('admin', 'assistente')),
  activo    boolean not null default true,
  criado_em timestamptz not null default now()
);

-- Agentes de vendas. "area" = Área Comercial (é o mesmo que Supervisor).
create table if not exists public.agentes (
  id          uuid primary key default gen_random_uuid(),
  id_agente   text not null unique,
  nome_agente text not null,
  area        text not null,
  activo      boolean not null default true,
  criado_em   timestamptz not null default now(),
  constraint agentes_campos_nao_vazios check (
    btrim(id_agente) <> '' and btrim(nome_agente) <> '' and btrim(area) <> ''
  )
);
create index if not exists agentes_area_idx on public.agentes (area);

-- Entregas de marcadores. Nunca se apagam: anulam-se.
create table if not exists public.entregas (
  id              uuid primary key default gen_random_uuid(),
  agente_id       uuid not null references public.agentes(id),
  quantidade      int  not null default 1 check (quantidade between 1 and 10),
  data_entrega    date not null,
  anulada         boolean not null default false,
  motivo_anulacao text,
  registado_por   uuid references public.perfis(id),
  criado_em       timestamptz not null default now(),
  alterado_por    uuid references public.perfis(id),
  alterado_em     timestamptz
);
create index if not exists entregas_agente_data_idx on public.entregas (agente_id, data_entrega desc);
create index if not exists entregas_data_idx        on public.entregas (data_entrega desc);


-- ---------------------------------------------------------------------
-- 2. FUNÇÕES AUXILIARES
-- ---------------------------------------------------------------------

create or replace function public.is_active_user()
returns boolean
language sql stable security definer
set search_path = public
as $$
  select exists (select 1 from public.perfis where id = auth.uid() and activo);
$$;

create or replace function public.is_admin()
returns boolean
language sql stable security definer
set search_path = public
as $$
  select exists (
    select 1 from public.perfis
    where id = auth.uid() and papel = 'admin' and activo
  );
$$;

-- Cria automaticamente o perfil (assistente) quando se cria um utilizador
create or replace function public.handle_new_user()
returns trigger
language plpgsql security definer
set search_path = public
as $$
begin
  insert into public.perfis (id, nome)
  values (
    new.id,
    coalesce(nullif(new.raw_user_meta_data ->> 'nome', ''), split_part(new.email, '@', 1))
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- Impede o admin de alterar o seu próprio papel/estado (evita ficar sem admin)
create or replace function public.proteger_perfil()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.id <> old.id then
    raise exception 'O identificador do perfil não pode ser alterado.';
  end if;
  if auth.uid() is not null and old.id = auth.uid()
     and (new.papel <> old.papel or new.activo <> old.activo) then
    raise exception 'Não pode alterar o seu próprio papel nem o seu estado.';
  end if;
  return new;
end;
$$;

drop trigger if exists perfis_proteger on public.perfis;
create trigger perfis_proteger
  before update on public.perfis
  for each row execute function public.proteger_perfil();


-- ---------------------------------------------------------------------
-- 3. FUNÇÕES DE NEGÓCIO (única forma de escrever em "entregas")
-- ---------------------------------------------------------------------

-- Registar entrega. Assistente: data = hoje (definida pelo servidor).
-- Admin: pode indicar outra data (correcção/histórico); nesse caso a regra
-- dos 60 dias não se aplica. Com data = hoje a regra aplica-se a todos.
create or replace function public.registar_entrega(
  p_agente_id  uuid,
  p_quantidade int  default 1,
  p_data       date default null
)
returns public.entregas
language plpgsql security definer
set search_path = public
as $$
declare
  v_hoje   date := (now() at time zone 'Africa/Maputo')::date;
  v_data   date;
  v_agente public.agentes%rowtype;
  v_ultima date;
  v_nova   public.entregas%rowtype;
begin
  if auth.uid() is null or not public.is_active_user() then
    raise exception 'Sem permissão: utilizador não autenticado ou inactivo.';
  end if;

  if p_data is not null and not public.is_admin() then
    raise exception 'Apenas o administrador pode definir a data da entrega.';
  end if;

  v_data := coalesce(p_data, v_hoje);
  if v_data > v_hoje then
    raise exception 'A data da entrega não pode ser futura.';
  end if;

  if p_quantidade is null or p_quantidade < 1 or p_quantidade > 10 then
    raise exception 'Quantidade inválida: indique um valor entre 1 e 10.';
  end if;

  select * into v_agente from public.agentes where id = p_agente_id;
  if not found then
    raise exception 'Agente não encontrado.';
  end if;
  if not v_agente.activo then
    raise exception 'Agente inactivo: não pode receber entregas.';
  end if;

  -- Evita dois registos simultâneos para o mesmo agente
  perform pg_advisory_xact_lock(hashtext(p_agente_id::text));

  if v_data = v_hoje then
    select max(data_entrega) into v_ultima
    from public.entregas
    where agente_id = p_agente_id and not anulada;

    if v_ultima is not null and v_hoje < v_ultima + 60 then
      raise exception 'Bloqueado: Última entrega em %. Próxima entrega disponível em: %',
        to_char(v_ultima, 'DD/MM/YYYY'),
        to_char(v_ultima + 60, 'DD/MM/YYYY');
    end if;
  end if;

  insert into public.entregas (agente_id, quantidade, data_entrega, registado_por)
  values (p_agente_id, p_quantidade, v_data, auth.uid())
  returning * into v_nova;

  return v_nova;
end;
$$;

-- Editar data e/ou quantidade de uma entrega (só admin; sem regra dos 60 dias)
create or replace function public.editar_entrega(
  p_entrega_id      uuid,
  p_nova_data       date,
  p_nova_quantidade int
)
returns public.entregas
language plpgsql security definer
set search_path = public
as $$
declare
  v_hoje date := (now() at time zone 'Africa/Maputo')::date;
  v_ent  public.entregas%rowtype;
begin
  if not public.is_admin() then
    raise exception 'Apenas o administrador pode editar entregas.';
  end if;
  if p_nova_data is null or p_nova_data > v_hoje then
    raise exception 'Data inválida: não pode estar em branco nem ser futura.';
  end if;
  if p_nova_quantidade is null or p_nova_quantidade < 1 or p_nova_quantidade > 10 then
    raise exception 'Quantidade inválida: indique um valor entre 1 e 10.';
  end if;

  select * into v_ent from public.entregas where id = p_entrega_id for update;
  if not found then
    raise exception 'Entrega não encontrada.';
  end if;
  if v_ent.anulada then
    raise exception 'Uma entrega anulada não pode ser editada.';
  end if;

  update public.entregas
     set data_entrega = p_nova_data,
         quantidade   = p_nova_quantidade,
         alterado_por = auth.uid(),
         alterado_em  = now()
   where id = p_entrega_id
   returning * into v_ent;

  return v_ent;
end;
$$;

-- Anular entrega (só admin; motivo obrigatório). Deixa de contar para os 60 dias.
create or replace function public.anular_entrega(
  p_entrega_id uuid,
  p_motivo     text
)
returns public.entregas
language plpgsql security definer
set search_path = public
as $$
declare
  v_ent public.entregas%rowtype;
begin
  if not public.is_admin() then
    raise exception 'Apenas o administrador pode anular entregas.';
  end if;
  if p_motivo is null or btrim(p_motivo) = '' then
    raise exception 'Indique o motivo da anulação.';
  end if;

  select * into v_ent from public.entregas where id = p_entrega_id for update;
  if not found then
    raise exception 'Entrega não encontrada.';
  end if;
  if v_ent.anulada then
    raise exception 'Esta entrega já está anulada.';
  end if;

  update public.entregas
     set anulada = true,
         motivo_anulacao = btrim(p_motivo),
         alterado_por = auth.uid(),
         alterado_em  = now()
   where id = p_entrega_id
   returning * into v_ent;

  return v_ent;
end;
$$;

-- Importação em massa de agentes (só admin). Recebe um array JSON de
-- {id_agente, nome_agente, area}. Insere novos e actualiza existentes
-- (nome e área); não altera o estado activo/inactivo.
create or replace function public.importar_agentes(p_linhas jsonb)
returns jsonb
language plpgsql security definer
set search_path = public
as $$
declare
  v_ins int := 0;
  v_upd int := 0;
begin
  if not public.is_admin() then
    raise exception 'Apenas o administrador pode importar agentes.';
  end if;
  if p_linhas is null or jsonb_typeof(p_linhas) <> 'array' then
    raise exception 'Formato inválido: esperava-se uma lista de agentes.';
  end if;

  with dados as (
    select btrim(x ->> 'id_agente')   as id_agente,
           btrim(x ->> 'nome_agente') as nome_agente,
           btrim(x ->> 'area')        as area
    from jsonb_array_elements(p_linhas) as x
  ),
  validos as (
    select distinct on (id_agente) id_agente, nome_agente, area
    from dados
    where coalesce(id_agente, '') <> ''
      and coalesce(nome_agente, '') <> ''
      and coalesce(area, '') <> ''
    order by id_agente
  ),
  op as (
    insert into public.agentes (id_agente, nome_agente, area)
    select id_agente, nome_agente, area from validos
    on conflict (id_agente) do update
      set nome_agente = excluded.nome_agente,
          area        = excluded.area
    returning (xmax = 0) as inserido
  )
  select count(*) filter (where inserido),
         count(*) filter (where not inserido)
    into v_ins, v_upd
    from op;

  return jsonb_build_object('inseridos', v_ins, 'actualizados', v_upd);
end;
$$;

-- Lista de áreas activas com o número de agentes (respeita a RLS)
create or replace function public.lista_areas()
returns table (area text, total bigint)
language sql stable security invoker
set search_path = public
as $$
  select a.area, count(*) as total
  from public.agentes a
  where a.activo
  group by a.area
  order by a.area;
$$;


-- ---------------------------------------------------------------------
-- 4. SEGURANÇA (RLS + permissões)
-- ---------------------------------------------------------------------

alter table public.perfis   enable row level security;
alter table public.agentes  enable row level security;
alter table public.entregas enable row level security;

-- Sem acesso para utilizadores anónimos
revoke all on public.perfis, public.agentes, public.entregas from anon;

-- Utilizadores autenticados: leitura; escrita só onde indicado
revoke all on public.perfis, public.agentes, public.entregas from authenticated;
grant select                 on public.perfis   to authenticated;
grant update (nome, papel, activo) on public.perfis to authenticated;   -- RLS: só admin
grant select, insert, update on public.agentes  to authenticated;       -- RLS: escrita só admin
grant select                 on public.entregas to authenticated;       -- escrita só via funções

-- Políticas
drop policy if exists perfis_select   on public.perfis;
drop policy if exists perfis_update   on public.perfis;
drop policy if exists agentes_select  on public.agentes;
drop policy if exists agentes_insert  on public.agentes;
drop policy if exists agentes_update  on public.agentes;
drop policy if exists entregas_select on public.entregas;

create policy perfis_select on public.perfis
  for select to authenticated
  using (id = auth.uid() or public.is_active_user());

create policy perfis_update on public.perfis
  for update to authenticated
  using (public.is_admin()) with check (public.is_admin());

create policy agentes_select on public.agentes
  for select to authenticated
  using (public.is_active_user());

create policy agentes_insert on public.agentes
  for insert to authenticated
  with check (public.is_admin());

create policy agentes_update on public.agentes
  for update to authenticated
  using (public.is_admin()) with check (public.is_admin());

create policy entregas_select on public.entregas
  for select to authenticated
  using (public.is_active_user());
-- Não existem políticas de INSERT/UPDATE/DELETE em "entregas": só as
-- funções registar_entrega / editar_entrega / anular_entrega escrevem lá.

-- Permissões de execução das funções
revoke execute on function public.registar_entrega(uuid, int, date)  from public, anon;
revoke execute on function public.editar_entrega(uuid, date, int)    from public, anon;
revoke execute on function public.anular_entrega(uuid, text)         from public, anon;
revoke execute on function public.importar_agentes(jsonb)            from public, anon;
revoke execute on function public.lista_areas()                      from public, anon;
revoke execute on function public.is_admin()                         from public, anon;
revoke execute on function public.is_active_user()                   from public, anon;

grant execute on function public.registar_entrega(uuid, int, date)  to authenticated;
grant execute on function public.editar_entrega(uuid, date, int)    to authenticated;
grant execute on function public.anular_entrega(uuid, text)         to authenticated;
grant execute on function public.importar_agentes(jsonb)            to authenticated;
grant execute on function public.lista_areas()                      to authenticated;
grant execute on function public.is_admin()                         to authenticated;
grant execute on function public.is_active_user()                   to authenticated;


-- ---------------------------------------------------------------------
-- 5. PRIMEIRO ADMINISTRADOR  (executar DEPOIS de criar o utilizador)
-- ---------------------------------------------------------------------
-- 1) Authentication > Users > Add user > Create new user
--    (marcar "Auto Confirm User").
-- 2) Substituir o email abaixo e executar:
--
--   update public.perfis
--      set papel = 'admin', nome = 'O seu nome'
--    where id = (select id from auth.users where email = 'o-seu-email@exemplo.com');


-- ---------------------------------------------------------------------
-- 6. TESTES (opcionais) — executar um bloco de cada vez
--    Substituir <UUID_ASSISTENTE>, <UUID_ADMIN> e <UUID_AGENTE>.
--    (UUID do utilizador: Authentication > Users; do agente: tabela agentes)
-- ---------------------------------------------------------------------
--
-- TESTE 1 — assistente regista (deve funcionar) e repete (deve BLOQUEAR):
--   begin;
--   select set_config('request.jwt.claims', json_build_object('sub','<UUID_ASSISTENTE>','role','authenticated')::text, true);
--   set local role authenticated;
--   select * from public.registar_entrega('<UUID_AGENTE>', 1);
--   select * from public.registar_entrega('<UUID_AGENTE>', 1);   -- erro: Bloqueado...
--   rollback;
--
-- TESTE 2 — assistente tenta definir a data (deve falhar):
--   begin;
--   select set_config('request.jwt.claims', json_build_object('sub','<UUID_ASSISTENTE>','role','authenticated')::text, true);
--   set local role authenticated;
--   select * from public.registar_entrega('<UUID_AGENTE>', 1, date '2026-01-01');   -- erro
--   rollback;
--
-- TESTE 3 — assistente tenta inserir directamente em entregas (deve falhar):
--   begin;
--   select set_config('request.jwt.claims', json_build_object('sub','<UUID_ASSISTENTE>','role','authenticated')::text, true);
--   set local role authenticated;
--   insert into public.entregas (agente_id, data_entrega) values ('<UUID_AGENTE>', current_date);  -- erro: permission denied
--   rollback;
--
-- TESTE 4 — admin define uma data antiga (deve funcionar):
--   begin;
--   select set_config('request.jwt.claims', json_build_object('sub','<UUID_ADMIN>','role','authenticated')::text, true);
--   set local role authenticated;
--   select * from public.registar_entrega('<UUID_AGENTE>', 1, date '2026-11-05');
--   rollback;
