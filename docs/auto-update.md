# Automatsko ažuriranje servera

Server (VPS) sam skida zadnji build moda i instalira ga kad nijedan meč ne traje. Build (`mod.ff`, `common_mp.ff`, `z_btd*.iwd`) i dalje nastaje na PC-u, a server preuzima gotove datoteke.

## Zašto se ne builda na serveru

`mod.ff` i `.iwd` rade CoD4 Mod Tools (`linker_pc.exe`, `converter.exe`, `asset_manager.exe`). To su Windows programi koji trebaju cijelu instalaciju igre (`raw/`, `zone_source/`, `devraw/`, `main/`, ...), a ona nije u gitu. Skriptu `mod.csv` i GSC (`sourcecode/`) server ima, ali bez alata i igre ne može složiti `mod.ff`.

| Pristup | Ocjena |
| --- | --- |
| **Build na PC-u, objava kao GitHub Release, VPS skida** (ovo je napravljeno) | Radi s alatima koje već imaš, server nikad ne vidi igru ni alate, provjera sha256, jednostavan rollback. Cijena: build mora netko pokrenuti na PC-u (ručno, ili `publish_build.ps1 -WatchMinutes`, PC mora biti uključen). |
| GitHub Actions (Windows runner) | Ne ide: runner nema CoD4 niti Mod Tools, a igra se ne smije i ne može uploadati u CI. |
| Wine na VPS-u | Teoretski moguće, ali traži kopiju cijele CoD4 instalacije i Mod Tools na serveru, Wine + 32-bitne biblioteke, i alati su GUI/zastarjeli (`mfc71.dll`). Krhko i nisam ga mogao provjeriti. Ostaje kao rezervna opcija ako PC ne smije biti uvjet. |

## Kako teče

1. Na PC-u izgradiš mod kao i do sada (u `Mods\btd`, iz zadnjeg commita s mastera) i pokreneš `tools\deploy\windows\publish_build.ps1`. Skripta provjeri da je commit na GitHubu, izračuna sha256 datoteka, napravi `btd-build.json` (commit + hashevi) i objavi release `build-<datum>-<commit>`.
2. Na VPS-u updater (unutar supervisora) svakih 10 minuta pita GitHub za zadnji release.
3. Skine datoteke u `btd_data/update/staging/` i provjeri veličinu i sha256.
4. Čeka mir: ni jedan zahtjev za meč, nijedan game server u meču ili s igračima.
5. `git merge --ff-only` na točno taj commit (cfg-ovi i alati odgovaraju buildu; lokalne neprimijenjene izmjene se ne diraju), stare datoteke ostanu u `btd_data/update/backups/` (hard link, bez dodatnog prostora), nove se zamijene.
6. Restart safe zona (`btd-lobby@N`), provjera da su `active`. Ako neka ne digne, vraćaju se stare datoteke i commit, a taj release se više ne pokušava sam.
7. Ako su se promijenili `tools/supervisor/*`, restart `btd-supervisor` (zadnji korak).

Build mora biti složen iz commita koji piše u manifestu: GSC je unutar `mod.ff`, pa server prati commit buildova, ne sam `master`. Commit koji još nema build ne ide na server.

## Uključivanje

Svježa instalacija (`install.sh`) sve to postavi: `"updates": {"enabled": true}` u `/etc/btd/supervisor.json`, root pomoćnik `btd-restart` i `btd-restart.path`. Postojeći server: ponovo pokreni `install.sh` (dodaje samo sekciju `updates` i pomoćnika, ništa ne prepisuje), zatim `sudo systemctl restart btd-supervisor`.

Zašto root pomoćnik: supervisor radi pod `NoNewPrivileges`, gdje `sudo` ne radi. Updater zato upiše datoteku `btd_data/update/restart.request`, a `btd-restart.path` pokrene `/usr/local/sbin/btd-restart-helper` koji smije izvesti samo `restart btd-lobby@N` i `restart btd-supervisor`.

Postavke (`updates` u `supervisor.json`): `enabled`, `auto`, `repo`, `check_minutes`, `keep_backups`, `drain`, `lobby_max_players`, ... Opis svih je na vrhu `tools/supervisor/btd_updater.py`.

- `drain: true`: dok update čeka, supervisor ne diže nove game servere (lobiji čekaju), pa se update ne zaglavi na prometnom serveru. Zadano ugašeno.
- `lobby_max_players: 0`: ne instaliraj dok netko stoji u safe zoni. Zadano -1 (restart safe zone ne čeka igrače, oni se ponovno spoje).
- Privatni repozitorij: `token_file` s putanjom do datoteke s GitHub tokenom (samo čitanje, izvan repozitorija).

## Web konzola

Kartica **Verzija i ažuriranje** (tab Serveri): instalirani i zadnji build, zadnja provjera, greška. Admin ima gumbe *Provjeri sada*, *Instaliraj kad nema meča* (stavlja update u red; ponovni pokušaj nakon neuspjeha) i prekidač *Automatski*. Svaka radnja ide u audit log.

## Naredbe

```sh
python3 mods/btd/tools/supervisor/btd_updater.py --config /etc/btd/supervisor.json status   # JSON stanje
python3 ... check                  # samo pogledaj ima li novog
python3 ... apply [--force]        # instaliraj ako je mir (--force: odmah)
python3 ... rollback               # vrati zadnji backup, taj build se ne instalira opet sam
python3 ... auto-on | auto-off
```

Umjesto ugrađene petlje u supervisoru može se koristiti systemd timer: `updates.enabled` ostavi `true`, a `sudo systemctl enable --now btd-update.timer` pokreće `btd_updater.py auto` svakih 10 minuta. Dovoljno je jedno od to dvoje; brava sprječava da rade istodobno.

## Potpuno automatski (PC + VPS)

**VPS:** `"follow_master": true` u `updates` (`install.sh` ga postavlja pri svakom pokretanju). Kad je server miran, git se pomiče na najnoviji `master` ako ta promjena ne treba build (nema ničega u `sourcecode/`, `custom_weapons/`, `custom_bosses/`, `mod.csv`, `source.iwd`): cfg-ovi, supervisor, skripte, docs. Safe zone se restartaju ako se promijenio `.cfg`, supervisor ako se promijenio `tools/supervisor/`. Sve ostalo čeka objavljeni build.

**PC:** `tools\deploy\windows\auto_publish.ps1` svakih 5 minuta radi `git fetch`; kad `master` ima commit koji traži build, povuče ga (ff-only), pokrene tvoju `-BuildCommand`, provjeri da je `mod.ff` nov i da je build prošao, pa pozove `publish_build.ps1`. Jedna instanca, neuspjeli commit se ne ponavlja 60 minuta. Uključivanje (jednom, nakon `gh auth login` i `git clone` u `F:\BeforeTheDawn-ReVamped`):

```powershell
powershell -ExecutionPolicy Bypass -File F:\BeforeTheDawn-ReVamped\tools\deploy\windows\auto_publish.ps1 -Install -BuildCommand 'powershell -ExecutionPolicy Bypass -File F:\btd-build\build_mod.ps1'
```

Registrira zadatak "BTD auto publish" (pokreće se pri prijavi, ponovno se diže ako stane). `-Uninstall` ga uklanja, log je u `%LOCALAPPDATA%\btd-publish\auto_publish.log`. `-BuildCommand` je tvoja skripta koja kopira izvore iz klona u `Mods\btd` i pokreće linker (`BTD_REPO_DIR`, `BTD_MOD_DIR`, `BTD_COMMIT` su joj dostupni); ona nije dio repozitorija jer točan postupak builda nije zapisan u njemu.

## Build na serveru (Wine, bez PC-a)

**Nije testirano na pravom stroju** (nema Wine-a ni alata u razvojnom okruženju); isprobaj ručno prije nego ga pustiš kao servis.

Skripte u `tools/deploy/linux/`: `build_mod_wine.sh` (iwd + `linker_pc.exe` pod Wineom), `publish_build.sh` (sha256, manifest, `gh release create`), `auto_publish.sh` (petlja kao `auto_publish.ps1`) i `btd-auto-publish.service`.

Priprema na VPS-u (kao korisnik koji će raditi build, npr. `btd`):

1. `sudo apt install wine wine32 xvfb python3 git gh` (trebaju 32-bitne biblioteke: `sudo dpkg --add-architecture i386`).
2. Kopiraj s PC-a cijelu CoD4 instalaciju s Mod Toolsima (mora imati `bin/linker_pc.exe`, `zone_source/mod.csv`, `raw/`, `main/`, `zone/`...) u `~/cod4`. Kopiraj i `z_btd.iwd`, `z_btd_models.iwd`, `zz_btd_thumbs.iwd`, `common_mp.ff` u mod folder (zadano klon repozitorija); `mod.ff` se gradi.
3. `git clone https://github.com/dorian997/BeforeTheDawn-ReVamped ~/BeforeTheDawn-ReVamped` i `gh auth login`.
4. Ručni probni build: `BTD_REPO_DIR=~/BeforeTheDawn-ReVamped BTD_GAME_DIR=~/cod4 tools/deploy/linux/build_mod_wine.sh`. Ako linker pod Wineom zapne (npr. `mfc71.dll`), probaj `winetricks mfc71` i `WINEPREFIX` s `WINEARCH=win32`.
5. Probna objava: `tools/deploy/linux/publish_build.sh`, pa `btd_updater.py status` na serveru.
6. Servis: `sudo cp tools/deploy/linux/btd-auto-publish.service /etc/systemd/system/`, namjesti `User=` i putanje, `sudo systemctl enable --now btd-auto-publish`. Log: `~/.local/state/btd-publish/auto_publish.log`.

Ako se na PC-u i na VPS-u istodobno vrti auto-publish, oba bi objavljivala isti commit: uključi samo jedan.

## PC strana

```powershell
# jednom: gh auth login
powershell -ExecutionPolicy Bypass -File tools\deploy\windows\publish_build.ps1          # nakon builda
# ili sam pull + build + objava kad master dobije nove commitove:
... publish_build.ps1 -WatchMinutes 10 -BuildCommand 'C:\put\do\tvoje\build_skripte.ps1'
```

Skripta odbija objavu ako commit nije na GitHubu, ako ima neprijavljenih izmjena u praćenim datotekama ili ako je `mod.ff` stariji od commita (`-Force` to zaobilazi). Nije poznato kako točno pokrećeš linker, pa `-BuildCommand` ostaje tvoj.

> **Nije testirano na pravom stroju.** `test_updater.py` provjerava cijeli tok s lokalnim git repozitorijima i lažnim GitHubom (preuzimanje, sha256, čekanje meča, fast-forward, backup, rollback, neuspjeli restart, request mod). Nisu pokrenuti: stvarni GitHub API, systemd/`btd-restart.path`, `install.sh` na VPS-u i `publish_build.ps1` (nema PowerShella ni Windowsa).
