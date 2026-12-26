# cueflow-mpv

Skrip untuk membangun **mpv dan FFmpeg khusus CueFlow** lewat GitHub Actions, untuk Linux dan Windows (x86_64).

Semua fitur mpv dan FFmpeg dimatikan lebih dulu, lalu hanya yang dipakai CueFlow yang dinyalakan. Kecuali satu: semua yang bisa **dibaca** FFmpeg tetap menyala (decoder, demuxer, parser), supaya berkas dengan codec langka pun bisa diputar.

## Hasil

| Berkas | Isi |
|---|---|
| `libmpv.so.2` / `libmpv-2.dll` | Pemutar, dengan pustaka lain selain FFmpeg sudah menyatu di dalamnya |
| `ffmpeg`, `ffprobe` (`.exe`) | Program kecil untuk memindai library, mengambil sampul, subtitle, dan suara |
| `libav…-cueflow.so.*`, `libsw…-cueflow.so.*` / `…-cueflow-*.dll` | FFmpeg, satu kali saja, dipakai bersama oleh ketiganya |
| `licenses/`, `BUILD-INFO.txt`, `SHA256SUMS` | Lisensi, versi dan commit setiap sumber, serta checksum |

Semua berkas itu harus tetap di satu folder, karena masing-masing mencari pustakanya di foldernya sendiri. Akhiran `-cueflow` (dan versi fungsi seperti `LIBAVCODEC_62_CUEFLOW`) menjaga agar tidak tertukar dengan FFmpeg milik sistem.

## Kode sumber

mpv, FFmpeg, dan sebagian besar pustakanya ada di `sources/` sebagai **submodule**: penunjuk ke commit tertentu di repo aslinya, bukan salinan kode. GitHub menampilkannya sebagai tautan.

`git clone` biasa hanya mengambil skrip, dan folder di `sources/` tetap kosong. GitHub Actions mengunduh isinya saat membangun. Beberapa pustaka lain diunduh sebagai arsip rilis resmi dengan checksum yang dicatat di `scripts/archives.sh`. Kalau suatu saat perlu melihat atau mengubah kode sumbernya di komputer sendiri, jalankan `scripts/get-sources.sh`.

Perubahan pada kode sumber hanya berupa tambalan kecil di `patches/`, yang dipasang saat membangun. Setiap berkas menjelaskan alasannya.

## Memakai GitHub Actions

1. Buat repo kosong di GitHub, lalu unggah isi folder ini ke cabang `main`.
2. Build berjalan sendiri setiap kali ada perubahan. Bisa juga lewat tab **Actions → build → Run workflow**.
3. Unduh hasilnya dari bagian **Artifacts**: `linux-x64.tar.zst` dan `windows-x64.tar.zst`. Buka dengan `tar -xf` di Linux, atau 7-Zip atau NanaZip versi baru di Windows.
4. Untuk menerbitkan rilis, buka **Actions → build → Run workflow** dan pilih `stable` (atau `test` untuk pra-rilis). Setelah semua tes lulus, GitHub Actions membuat tag sendiri, misalnya `v0.42.0-stable.1`: versi mpv, pilihan tadi, lalu nomor urut.

Setiap rilis berisi paket Linux dan Windows, kode sumber, `SHA256SUMS`, dan keterangan versi serta fitur yang aktif dan nonaktif. CueFlow cukup mengunduhnya saat dibangun, jadi berkas binernya tidak perlu masuk ke repo CueFlow:

```sh
gh release download v0.42.0-stable.1 -R akhsaul/cueflow-mpv -p '*-linux-x64.tar.zst' -p SHA256SUMS
sha256sum -c --ignore-missing SHA256SUMS
```

Alurnya: bangun Linux dan Windows → putar contoh video dan lagu di komputer bersih → terbitkan (kalau diminta).

## Memasang ke CueFlow

CueFlow mengunduh rilis yang tertulis di `gradle/cueflow-mpv.properties` saat dibangun, lalu memeriksa checksum-nya. Untuk naik versi, ganti versi dan kedua checksum di berkas itu.

Untuk mencoba tanpa memasang: `CUEFLOW_MPV_PATH=/path/ke/libmpv.so.2 CueFlow`, dengan pustaka FFmpeg di sebelahnya.

## Mengubah isinya

| Ingin | Ubah |
|---|---|
| Menambah filter, protokol, atau encoder | `features/ffmpeg.sh` |
| Menambah fitur mpv | `features/mpv.sh` |
| Menambah pustaka dari arsip rilis | `scripts/archives.sh` dan `scripts/build.sh` |
| Menaikkan versi | `scripts/set-version.sh ffmpeg n9.1`, lalu commit |

Kalau CueFlow memakai filter baru, tambahkan di sini juga. Tanpa itu CueFlow gagal memakainya walaupun berjalan baik dengan mpv dari distro.

Yang sengaja tidak ada: program `mpv`, Lua/JavaScript, tombol di layar, Wayland, VDPAU, menyimpan tangkapan layar, JACK langsung, serta huruf untuk subtitle di libass karena CueFlow menggambar subtitle sendiri.

Beberapa fitur bergantung pada komputer pengguna:

- **PipeWire** dibuka saat dipakai. Tanpa PipeWire, suara lewat PulseAudio atau ALSA.
- **Vulkan** juga dibuka saat dipakai. CueFlow memakainya untuk mengubah warna video HDR agar benar di monitor biasa; di Linux bisa juga lewat OpenGL.
- **Video 4K dikecilkan di kartu grafis sebelum disalin** kalau layarnya lebih kecil (`--hwdec-copy-max-width` dan `--hwdec-copy-max-height`, tambahan kita, hanya untuk VAAPI di Intel dan AMD). Tanpa itu, menyalin gambar 4K lebih lambat daripada filmnya di laptop sederhana.
- **DVD dan Blu-ray** yang diproteksi butuh `libdvdcss` atau `libaacs` di komputer pengguna. Paket ini tidak menyertakannya.
- **AMF** (Windows) butuh kartu grafis dan driver AMD. **VA-API di Windows** butuh driver `vaon12` dari Microsoft, yang tidak ada di Windows biasa.

## Membangun di komputer sendiri (Linux)

```bash
scripts/build-in-podman.sh                 # 2 prosesor, 4 GB RAM, prioritas terendah
tests/make-samples.sh samples              # butuh ffmpeg lengkap
python3 tests/smoke.py out/linux-x64 samples
```

## Kebutuhan di komputer pengguna

- **Linux:** glibc 2.35 ke atas (Ubuntu 22.04, Debian 12, Fedora 36, atau lebih baru), serta pustaka yang umum ada di desktop: ALSA, PulseAudio, VA-API (`libva`), X11, dan EGL. `scripts/check-libraries.sh` menghentikan build kalau ada pustaka lain yang ikut dibutuhkan.
- **Windows:** hanya DLL bawaan Windows.

## Lisensi

Skrip dan hasil build berlisensi GPL versi 3 (lihat `LICENSE`), sama seperti CueFlow. Saat membagikan hasilnya, sertakan folder `licenses/` dan sediakan kode sumbernya. Arsip `…-sources.tar.xz` di setiap rilis dibuat untuk itu.
