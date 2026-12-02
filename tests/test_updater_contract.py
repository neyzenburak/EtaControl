from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
def test_v3_contract():
 t=(ROOT/"GUNCELLE.ps1").read_text(encoding="utf-8-sig")
 assert "Get-EtaValidatedPublicRelease" in t and "EtaControl_PublicSource.zip" in t
 assert "codeload.github.com" not in t and "INSTITUTION_ZIP" in t
 assert (ROOT/"scripts/build_public_source.py").is_file()
