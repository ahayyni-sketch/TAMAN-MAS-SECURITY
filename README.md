# TAMAN MAS SECURITY
Security Guard Management System untuk Perumahan Taman Mas Residence.

## Isi aplikasi
- Login dan pendaftaran akun satpam menggunakan Supabase Auth. NIP dibuat otomatis oleh database dengan format `TMR-2026-01`, `TMR-2026-02`, dan seterusnya (tahun mengikuti tahun pendaftaran di WIB); tidak perlu diisi manual.
- Absen masuk dan pulang untuk shift malam 19.00–07.00 dengan foto selfie, waktu database, GPS, dan pemeriksaan radius geofence awal 250 meter.
- Satu check point patroli wajib pada pukul 00.00–01.00 WIB, dengan foto, GPS, dan catatan.
- Pengajuan cuti, izin tidak masuk, sakit, tukar jadwal, dan keperluan mendadak.
- Laporan kejadian dengan foto, lokasi, deskripsi, GPS, serta pengumuman internal otomatis.
- Panel pengurus untuk meninjau pengajuan dan melihat laporan (akun admin harus diaktifkan).
- Riwayat tugas dan tampilan responsif desktop/ponsel.

## Penting: gunakan proyek Supabase terpisah
ZIP sumber adalah aplikasi ATTENDIX UMP. Agar data satpam perumahan tidak bercampur dengan data karyawan UMP, aplikasi ini harus menggunakan proyek Supabase tersendiri.

### Setup Supabase
1. Buat proyek Supabase baru untuk Taman Mas Residence.
2. Buka SQL Editor dan jalankan seluruh file `supabase/setup.sql`.
3. Buka Authentication > Providers > Email. Aktifkan Email provider. Untuk uji internal, Anda dapat menonaktifkan Confirm email; untuk produksi, sebaiknya aktifkan verifikasi email.
4. Buka `js/config.js` dan isi:
   - `TMR_SUPABASE_URL`: Project URL.
   - `TMR_SUPABASE_ANON_KEY`: Publishable key (atau anon key lama).
   Jangan pernah memakai `service_role` key di browser.
5. Deploy folder ini ke GitHub lalu import repository di Vercel. Framework preset: Other; Root Directory: `./`; Build Command kosong; Output Directory: `.`.
6. Buka website melalui HTTPS dan izinkan kamera/lokasi saat diminta.

### Membuat akun pengurus
1. Daftarkan akun pengurus melalui halaman pendaftaran.
2. Di Supabase SQL Editor, jalankan perintah berikut dengan email pengurus yang benar:
```sql
update public.tmr_guard_profiles p
set role='admin'
from auth.users u
where p.id=u.id and u.email='EMAIL_PENGURUS';
```
3. Logout lalu login kembali. Panel Pengurus akan terbuka.

### WhatsApp pengurus
Nomor yang disetel: **0851-5537-6532**.

Alur laporan sudah disiapkan dengan dua mode:
1. **Otomatis melalui WhatsApp Cloud API:** kode Edge Function tersedia di `supabase/functions/notify-whatsapp/index.ts`. Setelah Edge Function di-deploy dan secret WhatsApp diatur, sistem akan mengirim ringkasan laporan dan foto bukti ke nomor pengurus tanpa petugas perlu menekan tombol kirim.
2. **Fallback:** jika Cloud API belum dikonfigurasi atau pengiriman otomatis gagal, sistem membuka chat WhatsApp dengan pesan yang sudah diisi. Petugas harus menekan tombol **Kirim**.

Agar mode otomatis aktif:
- Siapkan WhatsApp Business Platform / Cloud API, nomor pengirim bisnis, token permanen yang sesuai, dan Phone Number ID.
- Deploy Edge Function `notify-whatsapp` ke proyek Supabase.
- Atur Edge Function secrets: `WHATSAPP_TOKEN`, `WHATSAPP_PHONE_NUMBER_ID`, `WHATSAPP_ADMIN_TO=6285155376532`, dan `WHATSAPP_API_VERSION` sesuai versi Graph API yang aktif.
- Buat dan ajukan template WhatsApp bernama `tmr_security_incident` (atau atur nama lain melalui secret `WHATSAPP_TEMPLATE_NAME`) dengan **IMAGE header** dan empat placeholder body: `{{1}}` nama petugas, `{{2}}` kategori kejadian, `{{3}}` lokasi, `{{4}}` deskripsi. Template harus disetujui Meta. Bahasa default `id`; ubah dengan secret `WHATSAPP_TEMPLATE_LANGUAGE` bila template memakai bahasa lain.
- Kredensial API disimpan sebagai secret di Supabase, bukan di JavaScript frontend.

Sebelum langkah di atas selesai, pengiriman otomatis belum aktif; fallback WhatsApp siap-kirim tetap dapat digunakan.

### Lokasi dan batas GPS
Titik pusat yang dimasukkan:
- Latitude: `-7.3889959`
- Longitude: `109.2711206`
- Radius awal: `250 meter` (konfigurasi awal, bukan radius yang sudah dikonfirmasi pengurus).

GPS browser memerlukan izin lokasi dan HTTPS. Radius 250 meter diperiksa pada frontend dan divalidasi ulang oleh trigger database untuk absen masuk, absen pulang, dan check point. Jika pengurus ingin mengubah radius/titik pusat, ubah konstanta pada `index.html` dan fungsi validasi pada `supabase/setup.sql` agar nilainya sama.

### Catatan operasional
- Jadwal shift adalah 19.00 sampai 07.00 hari berikutnya.
- Check point satu kali per petugas per shift dan database menolak catatan di luar pukul 00.00–01.00 WIB.
- Akun pendaftaran pertama tidak otomatis menjadi admin. Pengurus harus mengaktifkan role admin melalui SQL.
- NIP satpam dibuat otomatis oleh database dalam urutan berkelanjutan per tahun (contoh `TMR-2026-01` sampai seterusnya). Petugas tidak mengisi NIP sendiri. Gunakan email masing-masing saat mendaftar.

### Deploy Edge Function WhatsApp
Dengan Supabase CLI yang sudah terhubung ke proyek:
```bash
supabase functions deploy notify-whatsapp
supabase secrets set WHATSAPP_TOKEN=TOKEN_META WHATSAPP_PHONE_NUMBER_ID=PHONE_NUMBER_ID WHATSAPP_ADMIN_TO=6285155376532 WHATSAPP_API_VERSION=v23.0 WHATSAPP_TEMPLATE_NAME=tmr_security_incident WHATSAPP_TEMPLATE_LANGUAGE=id
```
Sesuaikan versi Graph API dengan versi yang tersedia pada akun Meta Anda. Pastikan kebijakan template pesan WhatsApp Business dipenuhi.
