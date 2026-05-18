#!/usr/bin/env python3
import json
import os
import re
import sys
import subprocess
import argparse

def find_token_in_har(har_path):
    """Przeszukuje plik HAR w poszukiwaniu najnowszego tokena."""
    if not os.path.exists(har_path):
        return None
    
    try:
        with open(har_path, 'r', encoding='utf-8', errors='ignore') as f:
            content = f.read()
            # JWT Shapr3D zaczynają się od tego specyficznego nagłówka base64
            # Nagłówek: {"alg":"HS256","kid":"3","typ":"JWT"}
            header_b64 = "eyJhbGciOiJIUzI1NiIsImtpZCI6IjMiLCJ0eXAiOiJKV1QifQ"
            
            # Szukamy całych tokenów zaczynających się od tego nagłówka
            tokens = re.findall(header_b64 + r'\.[a-zA-Z0-9\._\-]+', content)
            
            if tokens:
                # Szukamy tokena, który ma w środku "access" (część payloadu)
                # Payload access tokena zawiera: "typ":"access" -> dHlwIjoiYWNjZXNz
                for t in reversed(tokens):
                    if "YWNjZXNz" in t:
                        return t
                # Jeśli nie znaleziono z flagą access, bierzemy ostatni jakikolwiek
                return tokens[-1]
                
    except Exception as e:
        print(f"Błąd podczas czytania pliku HAR: {e}", file=sys.stderr)
    return None

def main():
    parser = argparse.ArgumentParser(description="Wrapper dla shapr3d-download-glb.sh z automatycznym wydobywaniem tokena z plików HAR.")
    parser.add_argument("--shapr", required=True, help="Link do modelu Shapr3D")
    parser.add_argument("--har", default="/Users/c3l/Downloads/app.shapr3d.com.har", help="Ścieżka do pliku HAR")
    parser.add_argument("--token", help="Manualny token (jeśli podany, pomija HAR)")
    
    args = parser.parse_args()
    
    token = args.token or os.environ.get("SHAPR3D_BEARER_TOKEN")
    
    if not token:
        print(f"Brak tokena w argumentach/środowisku. Szukam w {args.har}...", file=sys.stderr)
        token = find_token_in_har(args.har)
        
    if not token:
        print("Nie znaleziono tokena w pliku HAR. Wyeksportuj nową sesję z przeglądarki do pliku .har", file=sys.stderr)
        sys.exit(1)
        
    print(f"Używam tokena: {token[:10]}...{token[-10:]}", file=sys.stderr)
    
    script_path = "/Users/c3l/shapr3d-glb-downloader/shapr3d-download-glb.sh"
    if not os.path.exists(script_path):
        script_path = "/Users/c3l/shapr3d-download-glb.sh"
    
    env = os.environ.copy()
    env["SHAPR3D_BEARER_TOKEN"] = token
    
    try:
        subprocess.run([script_path, "--shapr", args.shapr], env=env, check=True)
    except subprocess.CalledProcessError as e:
        print(f"Skrypt pobierania zakończył się błędem: {e}", file=sys.stderr)
        sys.exit(e.returncode)

if __name__ == "__main__":
    main()
