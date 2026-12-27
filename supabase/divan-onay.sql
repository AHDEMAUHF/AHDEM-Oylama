-- =====================================================================
-- AHDEM Oylama — DİVAN HESAPLARI (panelden kayıt + onay)
-- schema.sql'den SONRA çalıştırılır.
-- Supabase > OYLAMA projesi > SQL Editor > New query > bu dosyanın
-- tamamını yapıştır > Run. Tekrar çalıştırılabilir.
--
-- Mantık: Herkes divan sayfasından hesap açabilir ama hesap hiçbir yetkiyle
-- gelmez. Aşağıdaki fonksiyonların hepsi önce "çağıran divan mı?" diye bakar.
-- admins tablosuna istemci hâlâ doğrudan erişemez.
--
-- Bu projede doğrulama e-postası gönderilmez; hesaptaki ad ve e-posta
-- kişinin beyanıdır. Onaylamadan önce "onay kodu" kişiyle karşılaştırılır.
-- =====================================================================

-- ---------- 1. Onay bekleyenler (anonim vekil oturumları listelenmez) ----

create or replace function public.divan_bekleyenler()
returns table (user_id uuid, eposta text, ad text, kayit timestamptz)
language plpgsql stable security definer set search_path = public as $fn$
begin
  if not public.is_admin() then raise exception 'yetki yok' using errcode = '42501'; end if;
  return query
    select u.id, u.email::text, coalesce(u.raw_user_meta_data->>'ad', '')::text, u.created_at
      from auth.users u
     where coalesce(u.is_anonymous, false) = false
       and not exists (select 1 from public.admins a where a.user_id = u.id)
     order by u.created_at desc;
end
$fn$;

-- ---------- 2. Yetkili hesaplar --------------------------------------
-- kalici: SQL Editor'dan eklenen ana hesap; panelden kaldırılamaz.

create or replace function public.divan_listesi()
returns table (user_id uuid, eposta text, ad text, eklendi timestamptz, ben boolean, kalici boolean)
language plpgsql stable security definer set search_path = public as $fn$
begin
  if not public.is_admin() then raise exception 'yetki yok' using errcode = '42501'; end if;
  return query
    select u.id, u.email::text, coalesce(u.raw_user_meta_data->>'ad', '')::text,
           a.created_at, u.id = auth.uid(), coalesce(a.note, '') not like 'onaylayan: %'
      from public.admins a join auth.users u on u.id = a.user_id
     order by a.created_at;
end
$fn$;

-- ---------- 3. Onayla (kimin onayladığı not olarak saklanır) ----------

create or replace function public.divan_onayla(hedef uuid)
returns void
language plpgsql volatile security definer set search_path = public as $fn$
begin
  if not public.is_admin() then raise exception 'yetki yok' using errcode = '42501'; end if;
  if not exists (select 1 from auth.users u
                  where u.id = hedef and coalesce(u.is_anonymous, false) = false) then
    raise exception 'Bu hesap artık yok.' using errcode = 'P0001';
  end if;
  insert into public.admins (user_id, note)
    values (hedef, 'onaylayan: ' || coalesce((select u.email from auth.users u where u.id = auth.uid()), '?'))
    on conflict (user_id) do nothing;
end
$fn$;

-- ---------- 4. Yetkiyi kaldır ----------------------------------------
-- Kimse kendi yetkisini kaldıramaz, ana hesabınki hiç kaldırılamaz;
-- böylece panel sahipsiz kalmaz.

create or replace function public.divan_kaldir(hedef uuid)
returns void
language plpgsql volatile security definer set search_path = public as $fn$
begin
  if not public.is_admin() then raise exception 'yetki yok' using errcode = '42501'; end if;
  if hedef = auth.uid() then
    raise exception 'Kendi yetkinizi kaldıramazsınız.' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.admins a
              where a.user_id = hedef and coalesce(a.note, '') not like 'onaylayan: %') then
    raise exception 'Ana hesabın yetkisi panelden kaldırılamaz.' using errcode = 'P0001';
  end if;
  delete from public.admins where user_id = hedef;
end
$fn$;

-- ---------- 5. Reddet (bekleyen hesabı sil) --------------------------
-- Yetkili hesaplar ve anonim vekil oturumları buradan silinemez.

create or replace function public.divan_reddet(hedef uuid)
returns void
language plpgsql volatile security definer set search_path = public as $fn$
begin
  if not public.is_admin() then raise exception 'yetki yok' using errcode = '42501'; end if;
  if exists (select 1 from public.admins a where a.user_id = hedef) then
    raise exception 'Yetkili hesap silinemez. Önce yetkisini kaldırın.' using errcode = 'P0001';
  end if;
  delete from auth.users where id = hedef and coalesce(is_anonymous, false) = false;
end
$fn$;

-- ---------- 6. Kim çağırabilir ---------------------------------------

revoke all on function public.divan_bekleyenler() from public, anon;
revoke all on function public.divan_listesi()     from public, anon;
revoke all on function public.divan_onayla(uuid)  from public, anon;
revoke all on function public.divan_kaldir(uuid)  from public, anon;
revoke all on function public.divan_reddet(uuid)  from public, anon;

grant execute on function public.divan_bekleyenler() to authenticated;
grant execute on function public.divan_listesi()     to authenticated;
grant execute on function public.divan_onayla(uuid)  to authenticated;
grant execute on function public.divan_kaldir(uuid)  to authenticated;
grant execute on function public.divan_reddet(uuid)  to authenticated;

-- ---------- 7. Kontrol: 5 satır görmelisin ---------------------------

select proname as fonksiyon from pg_proc
 where pronamespace = 'public'::regnamespace
   and proname in ('divan_bekleyenler','divan_listesi','divan_onayla','divan_kaldir','divan_reddet')
 order by 1;
