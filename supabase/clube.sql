-- Brasa: Clube Brasa (número de atleta, números coletivos do mês e provas em comum)
-- Rode DEPOIS de schema.sql e jogo.sql: SQL Editor > New query > colar tudo > Run. Pode rodar de novo.
-- Privacidade: só devolve contagens. Nenhum nome, e grupos de prova só aparecem com 2 atletas ou mais.

-- prova-alvo guardada em perfis.config.alvo (texto JSON gravado pelo app, ou objeto)
create or replace function public.clube_alvo(c jsonb)
returns jsonb language plpgsql immutable set search_path = '' as $$
begin
  if c is null or c -> 'alvo' is null then return null; end if;
  if jsonb_typeof(c -> 'alvo') = 'object' then return c -> 'alvo'; end if;
  if jsonb_typeof(c -> 'alvo') = 'string' and c ->> 'alvo' <> '' then return (c ->> 'alvo')::jsonb; end if;
  return null;
exception when others then return null;
end $$;

-- cidade comparável: "Vitória, ES" e "vitoria" viram "vitoria"
create or replace function public.clube_cid(t text)
returns text language sql immutable set search_path = '' as $$
  select nullif(translate(lower(trim(split_part(coalesce(t, ''), ',', 1))),
    'áàâãäéèêëíìîïóòôõöúùûüç', 'aaaaaeeeeiiiiooooouuuuc'), '');
$$;

create or replace function public.clube()
returns jsonb language plpgsql security definer set search_path = '' stable as $$
declare
  me uuid := auth.uid();
  tz text := 'America/Sao_Paulo';
  hoje date := (now() at time zone tz)::date;
  ini date := date_trunc('month', now() at time zone tz)::date;
  meu jsonb;
  m_data date;
  m_cid text;
  res jsonb;
begin
  if me is null then return null; end if;
  select public.clube_alvo(p.config) into meu from public.perfis p where p.id = me;
  begin m_data := (meu ->> 'data')::date; exception when others then m_data := null; end;
  m_cid := public.clube_cid(coalesce(meu ->> 'cid', (select p.config ->> 'cidade' from public.perfis p where p.id = me)));

  with socios as (
    select p.id, p.config, row_number() over (order by p.criado_em, p.id) as n
    from public.perfis p where p.consentimento_em is not null
  ),
  alvos as (
    select s.id, (public.clube_alvo(s.config) ->> 'data') as d,
      public.clube_cid(coalesce(public.clube_alvo(s.config) ->> 'cid', s.config ->> 'cidade')) as cid,
      trim(split_part(coalesce(public.clube_alvo(s.config) ->> 'cid', s.config ->> 'cidade', ''), ',', 1)) as cid_txt
    from socios s where public.clube_alvo(s.config) is not null
  ),
  alvos_ok as (
    select a.id, a.d::date as d, a.cid, a.cid_txt from alvos a
    where a.d ~ '^\d{4}-\d{2}-\d{2}$' and a.d::date >= hoje
  ),
  mes as (
    select count(*)::int as treinos, count(distinct r.user_id)::int as atletas,
      coalesce(sum(case when jsonb_typeof(r.dados -> 'durMin') = 'number' then (r.dados ->> 'durMin')::numeric end), 0) / 60 as horas
    from public.registros r where r.data >= ini and r.data < (ini + interval '1 month')::date
  ),
  ativos30 as (
    select count(distinct r.user_id)::int as n from public.registros r where r.data >= hoje - 30
  )
  select jsonb_build_object(
    'numero', (select s.n from socios s where s.id = me),
    'atletas', (select count(*) from socios),
    'mes', (select jsonb_build_object('treinos', m.treinos, 'atletas', m.atletas, 'horas', round(m.horas, 1)) from mes m),
    'meta', (select (ceil(greatest(a.n, 10) * 8 / 50.0) * 50)::int from ativos30 a),
    'prova', case when m_data is null or m_data < hoje then null else jsonb_build_object(
        'mesmo_dia', (select count(*) from alvos_ok a where a.d = m_data and a.id <> me),
        'mesma_prova', case when m_cid is null then 0 else
          (select count(*) from alvos_ok a where a.d = m_data and a.cid = m_cid and a.id <> me) end) end,
    'provas', coalesce((select jsonb_agg(x order by x.data, x.n desc) from (
        select a.d as data, (array_agg(a.cid_txt order by a.cid_txt))[1] as cidade, count(*)::int as n
        from alvos_ok a where a.cid is not null
        group by a.d, a.cid having count(*) >= 2
        order by a.d limit 6) x), '[]'::jsonb)
  ) into res;
  return res;
end $$;
revoke all on function public.clube() from public, anon;
grant execute on function public.clube() to authenticated;
revoke all on function public.clube_alvo(jsonb) from public, anon, authenticated;
revoke all on function public.clube_cid(text) from public, anon, authenticated;
grant execute on function public.clube_alvo(jsonb) to authenticated;
grant execute on function public.clube_cid(text) to authenticated;
