# Instrukcja wydobywania tokena Shapr3D (HAR)

Jeśli nie chcesz ręcznie kopiować tokena Bearer, możesz użyć automatycznego parsera, który wyciągnie go z pliku sesji `.har`.

## Jak wyeksportować plik HAR?

### Google Chrome / Brave / Edge
1. Otwórz model Shapr3D w przeglądarce.
2. Naciśnij `F12` (lub `Cmd+Opt+I` na Macu), aby otworzyć **DevTools**.
3. Przejdź do zakładki **Network** (Sieć).
4. Odśwież stronę (`Cmd+R`), aby zarejestrować ruch.
5. Kliknij prawym przyciskiem myszy na dowolnym zapytaniu (np. `refresh-token`) i wybierz **"Save all as HAR with content"**.
6. Zapisz plik jako `app.shapr3d.com.har` w katalogu `Downloads`.

### Mozilla Firefox
1. Otwórz model Shapr3D.
2. Naciśnij `F12` (lub `Cmd+Opt+E`), aby otworzyć **Sieć**.
3. Odśwież stronę.
4. Kliknij ikonę zębatej ikony (Ustawienia) w prawym górnym rogu panelu sieci lub kliknij prawym przyciskiem na listę i wybierz **"Zapisz wszystko jako plik HAR"**.
5. Zapisz plik w `Downloads`.

## Użycie parsera
Skrypt `shapr_har_parser.py` automatycznie znajdzie najnowszy token w pliku HAR i uruchomi pobieranie.

```bash
python3 shapr_har_parser.py --shapr https://app.shapr3d.com/p/...
```

Domyślnie skrypt szuka pliku w: `~/Downloads/app.shapr3d.com.har`.
Możesz zmienić ścieżkę używając `--har /inna/sciezka.har`.
