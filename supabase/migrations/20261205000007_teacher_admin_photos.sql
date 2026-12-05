-- لا تنبيه "عميل محتمل" عند إنشاء حساب معلم من لوحة التحكم (is_teacher في البيانات الوصفية)
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare m jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
begin
  insert into public.profiles (id, email, full_name, country, native_language, level, timezone)
  values (new.id, new.email,
          coalesce(nullif(m->>'full_name',''), split_part(new.email,'@',1)),
          m->>'country', m->>'native_language',
          coalesce(nullif(m->>'level',''), 'مبتدئ'),
          coalesce(nullif(m->>'timezone',''), 'UTC'))
  on conflict (id) do nothing;
  if coalesce(m->>'is_teacher','') <> 'true' then
    insert into public.notifications (user_id, type, body, channels)
    select p.id, 'info',
           'عميل محتمل جديد: ' || coalesce(nullif(m->>'full_name',''), new.email) ||
           coalesce(' من ' || nullif(m->>'country',''), ''),
           '{in_app}'
    from public.profiles p where p.role = 'admin';
  end if;
  return new;
end $$;
revoke execute on function public.handle_new_user() from public, anon, authenticated;

-- صور المعلمين في Storage: قراءة عامة، والرفع للمدير أو للمعلم نفسه
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('teacher-photos', 'teacher-photos', true, 2097152, array['image/jpeg','image/png','image/webp'])
on conflict (id) do nothing;

drop policy if exists teacher_photos_write  on storage.objects;
drop policy if exists teacher_photos_update on storage.objects;
drop policy if exists teacher_photos_delete on storage.objects;
create policy teacher_photos_write on storage.objects for insert to authenticated
  with check (bucket_id = 'teacher-photos' and (public.is_admin() or name like auth.uid()::text || '%'));
create policy teacher_photos_update on storage.objects for update to authenticated
  using (bucket_id = 'teacher-photos' and (public.is_admin() or name like auth.uid()::text || '%'));
create policy teacher_photos_delete on storage.objects for delete to authenticated
  using (bucket_id = 'teacher-photos' and public.is_admin());
