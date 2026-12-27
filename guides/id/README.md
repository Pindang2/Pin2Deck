[Pin2Deck](../../README.md) / [English](../en/README.md) · [한국어](../ko/README.md) · [日本語](../ja/README.md) · **Bahasa Indonesia**

# Panduan Pengguna Pin2Deck

**Pin2Deck 1.0.0**  ·  Windows + Android

Hubungkan PC Windows dan perangkat Android ke jaringan yang sama. Ikuti bagian 1–4 sampai statistik PC muncul di ponsel. Untuk membuat tombol pertama, buka bagian 12–13. Tangkapan layar menggunakan tata letak bawaan dan data contoh.

## Daftar isi

[Memilih perangkat untuk dasbor yang selalu menyala](#device-guide)

01. [Menjalankan Pin2Deck di Windows](#section-01)
02. [Memilih dan memasang aplikasi Android](#section-02)
03. [Memasangkan perangkat melalui QR atau ADB](#section-03)
04. [Mengatur orientasi dan ukuran tampilan](#section-04)
05. [Mengganti seluruh dasbor dengan profil](#section-05)
06. [Mengenal editor dan Info PC](#section-06)
07. [Menambah dan menata widget](#section-07)
08. [Mengontrol pemutaran media](#section-08)
09. [Mengatur perangkat audio dan volume aplikasi](#section-09)
10. [Menghubungkan Discord](#section-10)
11. [Menggunakan kontrol suara dan pemicu Discord](#section-11)
12. [Membuat tombol kustom](#section-12)
13. [Merangkai tindakan menjadi makro](#section-13)
14. [Menghubungkan dan mengontrol OBS Studio](#section-14)
15. [Mengelola tema, preset dan cadangan](#section-15)
16. [Pintasan dan pemecahan masalah](#section-16)

<a id="device-guide"></a>

## Memilih perangkat untuk dasbor yang selalu menyala

Panduan ini berisi saran untuk penggunaan dalam waktu lama. Anda tetap bisa memakai Pin2Deck meskipun perangkat Anda tidak memenuhi semua kriteria berikut.

- **Layar** — Pilih LCD jika memungkinkan. Tombol dan panel tetap berada di posisi yang sama selama berjam-jam. Hindari OLED, AMOLED, dan layar lain yang rentan mengalami [bekas gambar permanen (burn-in)](https://support.apple.com/en-us/109039).
- **Pilihan daya terbaik** — Untuk pemasangan permanen, pilih perangkat seperti Toss Front yang sejak awal dirancang untuk beroperasi hanya dengan daya eksternal tanpa baterai.
- **Perangkat dengan baterai** — Utamakan perangkat dengan [batas pengisian daya](https://www.samsung.com/ca/support/mobile-devices/set-a-maximum-charge-level-on-your-samsung-galaxy/) bawaan **85% atau kurang**. Pilih 80% atau 85% di pengaturan perangkat. Jika fitur ini tidak tersedia dan perangkat sudah memiliki akses root, pertimbangkan [AccA](https://github.com/MatteCarra/AccA) untuk mengatur [ACC](https://github.com/VR-25/acc). Dukungan bergantung pada perangkat dan kernel. Pastikan pengisian benar-benar berhenti pada batas yang dipilih.

> **Keselamatan** — Ikuti petunjuk produsen mengenai daya dan pengisian baterai. Jika perangkat terasa sangat panas atau baterai menggembung, segera hentikan penggunaan dan pengisian daya, lalu hubungi produsen.

<a id="section-01"></a>

## 01 · Menjalankan Pin2Deck di Windows

Ekstrak seluruh isi ZIP Windows ke satu folder. Biarkan folder editor berdampingan dengan **pin2deck-server.exe**, lalu jalankan berkas tersebut. Layar penyiapan akan terbuka saat pertama kali dijalankan.

![Menjalankan Pin2Deck di Windows](images/01-start.png)

Pilih bahasa dan tampilan di kanan atas, lalu klik **Mulai**. Untuk membuka kembali editor atau mengaktifkan mulai otomatis saat masuk ke Windows, klik kanan ikon Pin2Deck di area notifikasi. Biarkan host berjalan selama dasbor digunakan.

<a id="section-02"></a>

## 02 · Memilih dan memasang aplikasi Android

Pilih opsi untuk memasang Pin2Deck di ponsel. Aplikasi reguler merender dasbor langsung di perangkat. Untuk perangkat lama dengan Android 4.0 atau lebih baru, pilih **Nano**. Windows akan merender tampilan dan mengirimkannya ke Nano.

![Memilih dan memasang aplikasi Android](images/02-install.png)

Simpan APK, pindahkan ke Android dan buka berkasnya, atau gunakan ADB seperti dijelaskan di bawah. Jika aplikasi sudah terpasang, pilih **Pasangkan ponsel**. Anda juga bisa melewati tahap ini dan membuka ikon ponsel nanti.

<a id="section-03"></a>

## 03 · Memasangkan perangkat melalui QR atau ADB

**Kode QR** — Di Windows pilih **Hubungkan ponsel → Hubungkan perangkat baru**. Di aplikasi reguler, ketuk ikon tautan untuk menghubungkan perangkat baru. Di Nano, pilih pemindai QR host. Izinkan akses kamera dan arahkan ke layar PC. Klik kode QR untuk memperbesarnya. Kode hanya berlaku sekali dan kedaluwarsa setelah tiga menit.

![Memasangkan perangkat melalui QR atau ADB](images/03-pair.png)

**ADB** — Izinkan proses debug USB atau nirkabel pada PC tepercaya. Buka **Panduan instalasi · Hubungkan via ADB**, pilih aplikasi dan periksa nama perangkat. Klik **Hubungkan via ADB**. Untuk instalasi baru, centang **Hubungkan setelah instalasi**, lalu klik tombol instalasi. Setelah tersambung, Anda bisa mematikan proses debug.

**Periksa hasilnya** — Status terhubung muncul di bawah nama perangkat dan nilai CPU berubah. Jika daftar kosong, periksa izin ADB lalu pindai ulang. Jika Android lama tidak mendukung transfer, buat kode QR baru. Hapus pasangan hanya untuk perangkat yang tidak digunakan lagi.

<a id="section-04"></a>

## 04 · Mengatur orientasi dan ukuran tampilan

Ketuk roda gigi di aplikasi reguler. Pilih orientasi potret, lanskap, atau ikuti perangkat. **Zoom panel** dapat diatur dari 75% hingga 200% dengan kenaikan 5%. Pada 100%, panel pas di layar. Setelah memperbesar, aktifkan mode geser di bagian atas dan seret panel. Matikan mode itu untuk menggunakan tombol.

![Mengatur orientasi dan ukuran tampilan](images/04-phone.png)

Bahasa menu aplikasi dapat diatur terpisah. Label bawaan mengikuti bahasa editor Windows. Teks buatan Anda tetap sama. Di Nano, pilih orientasi pada layar koneksi. Jika gambar tersendat, klik roda gigi di sebelah Nano pada daftar perangkat Windows dan turunkan resolusi atau FPS.

<a id="section-05"></a>

## 05 · Mengganti seluruh dasbor dengan profil

Klik nama profil di kiri atas. Pilih profil lanskap (1280 × 632) atau profil potret (800 × 1137) untuk layar tegak. Pergantian profil berlaku untuk semua perangkat yang terhubung.

![Mengganti seluruh dasbor dengan profil](images/05-profiles.png)

Gunakan **Profil baru** untuk menyalin konfigurasi saat ini sebelum bereksperimen atau mulai dari tata letak bawaan. Gunakan ⋮ untuk mengganti nama atau menghapus profil yang tidak aktif. Profil menyimpan panel beserta tindakannya. Pasangan perangkat dan orientasi tetap sama.

<a id="section-06"></a>

## 06 · Mengenal editor dan Info PC

Tab di atas memilih panel. Daftar lapisan ada di kiri, kanvas di tengah dan properti pilihan di kanan. Klik area kosong untuk melihat properti panel. Di **Kanvas**, ambil ukuran area tampilan ponsel atau masukkan sendiri. Semua panel dalam satu profil menggunakan ukuran yang sama.

![Mengenal editor dan Info PC](images/06-desk.png)

Pada **Info PC**, pilih teks CPU dan periksa sumber data serta satuannya. Gunakan indikator batang atau lingkaran untuk persentase, grafik untuk perubahan dari waktu ke waktu dan daftar disk untuk kapasitas. Jika muncul tanda pisah, periksa koneksi dan ketersediaan data di PC.

<a id="section-07"></a>

## 07 · Menambah dan menata widget

Buka **Tambah widget**, cari nama atau perluas kategori, lalu klik +. Anda juga bisa mengeklik kanan area kosong pada kanvas. Seret widget untuk memindahkannya atau tarik sudutnya untuk mengubah ukuran. Aktifkan pelekatan ke kisi dan objek agar posisi sejajar.

![Menambah dan menata widget](images/07-widgets.png)

**Teks dan bentuk** — Masukkan label tetap atau hubungkan teks ke data. Untuk latar kartu, pilih warna dan radius sudut bentuk, kirim ke paling belakang, lalu kunci.

**Gambar** — Pilih berkas, seret dari File Explorer atau tempel PNG maupun SVG. Letakkan di atas gambar yang ada untuk menggantinya. Atur warna dan radius sudut, atau masukkan URL gambar beserta interval pembaruan.

**Tampilan web** — Atur URL, zoom dan latar transparan. Aktifkan pratinjau langsung, lalu klik pratinjau di properti widget. Latar bawaan situs bisa tetap terlihat. Nano mendukung ketukan dan gulir tanpa masukan papan ketik.

<a id="section-08"></a>

## 08 · Mengontrol pemutaran media

Putar lagu atau video di Windows. Pada **Media**, pilih aplikasi dari daftar sesi. Periksa judul dan artis, lalu gunakan tombol sebelumnya, putar/jeda dan berikutnya. Seret bilah progres untuk berpindah posisi.

![Mengontrol pemutaran media](images/08-media.png)

Gaya tombol dan bilah progres bisa dipilih secara terpisah. Hubungkan widget gambar ke sampul album. Jika pemutar tidak menyediakan informasi atau kontrol tertentu ke Windows, kolomnya bisa kosong atau tombolnya nonaktif.

<a id="section-09"></a>

## 09 · Mengatur perangkat audio dan volume aplikasi

Pada **Volume**, pilih speaker untuk keluaran dan mikrofon untuk masukan. Pemilih perangkat bisa berupa menu tarik-turun atau daftar tombol radio. Saat aplikasi mengeluarkan suara, geser pengatur volumenya atau klik ikon speaker untuk membisukan.

![Mengatur perangkat audio dan volume aplikasi](images/09-audio.png)

Buka **Pengaturan → Edit perangkat audio** untuk menyingkat nama tampilan, mengatur urutan dan menyembunyikan keluaran. Pada properti volume aplikasi, kelompokkan sesi berdasarkan keluaran atau tampilkan tab per perangkat untuk membedakan beberapa jalur suara dari aplikasi yang sama.

<a id="section-10"></a>

## 10 · Menghubungkan Discord

Masuk ke Discord di Windows, lalu buka **Pengaturan → Pengaturan Discord**. Masukkan Client ID dan Client Secret dari aplikasi pengembang Discord yang memiliki akses RPC. Jika Anda mendaftarkan Redirect URI, masukkan alamat yang sama.

![Menghubungkan Discord](images/10-rpc.png)

Klik **Simpan dan beri otorisasi**, lalu periksa permintaan di Discord. Kontrol suara memerlukan `rpc`, `rpc.voice.read` dan `rpc.voice.write`. Jika gagal, periksa izin dan alamat pengalihan. Jangan bagikan Client Secret.

<a id="section-11"></a>

## 11 · Menggunakan kontrol suara dan pemicu Discord

Masuk ke saluran suara dan periksa nama serta daftar pesertanya. Anda bisa mengatur mikrofon, headset, volume masukan dan keluaran, atau keluar dari saluran. Tahan PTT selama berbicara. Uji papan suara di saluran pribadi terlebih dahulu karena peserta lain dapat mendengarnya.

![Menggunakan kontrol suara dan pemicu Discord](images/11-discord.png)

Pilih foto profil, nama, status, penggeser dan angka pada widget peserta. Daftar vertikal menampilkan penggeser tegak tanpa nama. Pada **Pemicu Discord**, pilih tindakan untuk bergabung ke saluran suara, menampilkan saluran atau memutar suara dari server tertentu.

<a id="section-12"></a>

## 12 · Membuat tombol kustom

Pilih **Tombol → Tambah widget → Dasar → Tombol kustom**. Tentukan label dan ikon, lalu buka editor tindakan. Tambahkan tindakan untuk menjalankan program, mengirim kombinasi tombol, membuka berkas atau membuka URL.

![Membuat tombol kustom](images/12-buttons.png)

Sebagai uji coba, jalankan program `calc.exe`. Simpan tindakan dan tata letak, lalu ketuk tombol di Android. Kalkulator akan terbuka di PC. Kombinasi tombol dikirim ke jendela aktif, jadi periksa jendela tujuan terlebih dahulu.

<a id="section-13"></a>

## 13 · Merangkai tindakan menjadi makro

Setiap ketukan menjalankan langkah dari atas ke bawah. Gunakan **Tambah tindakan** untuk menjalankan program, menunggu 500 milidetik, lalu mengirim pintasan. Perpanjang jeda jika jendela lambat terbuka. Batasnya 32 langkah, 30 detik per jeda dan total jeda 60 detik.

![Merangkai tindakan menjadi makro](images/13-macro.png)

Buat widget gambar atau tampilan web terlebih dahulu, lalu pilih sebagai target untuk mengubah URL, mengganti gambar atau memulihkan nilai bawaan. Anda juga dapat memilih adegan OBS. Klik **Simpan tindakan**, lalu tekan Ctrl+S.

<a id="section-14"></a>

## 14 · Menghubungkan dan mengontrol OBS Studio

Pada PC yang sama, buka **Alat → Pengaturan Server WebSocket** di OBS dan aktifkan server. Buka **Pengaturan → Hubungkan OBS Studio** di Pin2Deck. Samakan port dan kata sandinya. Port awal adalah 4455 pada 127.0.0.1.

![Menghubungkan dan mengontrol OBS Studio](images/14-obs.png)

Setelah terhubung, perluas OBS di daftar widget. Tambahkan kontrol adegan, visibilitas sumber, mixer, pratinjau program dan status keluaran. Gunakan adegan uji terlebih dahulu. Pisahkan tombol siaran dan rekaman agar tidak salah tekan.

<a id="section-15"></a>

## 15 · Mengelola tema, preset dan cadangan

Di **Pengaturan**, pilih tema editor dan **Tema warna klien** secara terpisah. Mulai dari palet atau warna utama, lalu sesuaikan latar panel dan warna tiap widget.

![Mengelola tema, preset dan cadangan](images/15-settings.png)

**Satu panel** — Klik area kosong dan simpan preset. Buka Preset untuk mengganti nama, menghapus, mengekspor atau mengimpor. Anda juga bisa memilih preset ketika membuat panel dengan Ctrl+N.

**Seluruh profil** — Simpan perubahan dan pilih **Ekspor cadangan** sebelum mengubah banyak hal. Tinjau hasil impor dan tekan Ctrl+S untuk menerapkannya. Baca perintah PowerShell atau CMD dari preset eksternal sebelum menyetujui. Hapus informasi pribadi dari teks pemeriksaan sebelum membagikannya. Setujui hanya tindakan yang Anda pahami.

<a id="section-16"></a>

## 16 · Pintasan dan pemecahan masalah

**Pilihan dan posisi** — Shift+klik untuk memilih beberapa objek, Ctrl+klik untuk memilih isi grup. Ctrl+G untuk mengelompokkan, Ctrl+Shift+G untuk memisahkan. Panah menggeser 1 piksel, Shift+panah 10 piksel. Ctrl+L mengunci atau membuka kunci. `Ctrl+[` dan `Ctrl+]` mengubah urutan lapisan.

![Pintasan dan pemecahan masalah](images/16-keys.png)

**Salin dan navigasi** — Tekan Ctrl+C atau Ctrl+X, pindah tab, lalu Ctrl+V. Ctrl+D membuat duplikat. Gunakan Ctrl+roda tetikus untuk zoom. Seret sambil menahan tombol tengah atau spasi. Alt+/ menyesuaikan kanvas ke layar.

**Pemulihan** — Ctrl+Z membatalkan, Ctrl+Y atau Ctrl+Shift+Z mengulangi. Kembali ke versi terakhir yang disimpan hanya jika Anda ingin membuang semua perubahan yang belum disimpan. Jika ponsel belum diperbarui, periksa penyimpanan dengan Ctrl+S, profil aktif dan koneksi perangkat.
