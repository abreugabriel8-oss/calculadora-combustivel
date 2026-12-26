-- Brasa: travas de segurança extras (dez/2026)
-- SQL Editor > New query > colar tudo > Run. Pode rodar de novo sem problema.
--
-- 1. Freio contra enxurrada na tabela de erros.
--    A tabela erros_app aceita envio de qualquer visitante (de propósito: quem ainda não tem conta
--    também pode encontrar erro). Os tamanhos dos campos já são limitados. Faltava um teto de volume:
--    se alguém tentar lotar o banco com envios automáticos, o excesso é descartado em silêncio.
--    Limites: 60 erros por minuto e 3.000 por dia no total. O app real manda no máximo 8 por visita.

create index if not exists erros_app_criado on public.erros_app (criado_em desc);

create or replace function public.erros_app_freio()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if (select count(*) from public.erros_app where criado_em > now() - interval '1 minute') >= 60
     or (select count(*) from public.erros_app where criado_em > now() - interval '1 day') >= 3000 then
    return null;  -- descarta este envio, sem erro para quem mandou
  end if;
  -- quem envia não escolhe a data
  new.criado_em := now();
  return new;
end $$;
revoke all on function public.erros_app_freio() from public, anon, authenticated;

drop trigger if exists erros_app_freio on public.erros_app;
create trigger erros_app_freio before insert on public.erros_app
  for each row execute function public.erros_app_freio();

-- 2. Conferência rápida: lista funções do esquema public que visitantes sem login conseguem executar.
--    O esperado são só estas duas: convite_info (tela de convite antes do login) e meu_acesso.
--    Se aparecer qualquer outra, me mande o resultado.
select p.proname as funcao_liberada_para_visitante
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
order by 1;
