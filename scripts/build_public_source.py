from pathlib import Path
import argparse,hashlib,json,subprocess,zipfile
ROOT=Path(__file__).resolve().parents[1]
DENIED={".zip",".db",".sqlite",".sqlite3",".xls",".xlsx",".xlsm",".csv",".mac",".png",".jpg",".jpeg",".pdf",".pyc"}
def main():
 p=argparse.ArgumentParser();p.add_argument("--output-dir",type=Path,required=True);a=p.parse_args()
 if subprocess.run(["git","status","--porcelain","--untracked-files=no"],cwd=ROOT,check=True,capture_output=True,text=True).stdout:raise SystemExit("Tracked worktree must be clean")
 commit=subprocess.run(["git","rev-parse","HEAD"],cwd=ROOT,check=True,capture_output=True,text=True).stdout.strip().lower()
 names=[x.decode() for x in subprocess.run(["git","ls-files","-z"],cwd=ROOT,check=True,capture_output=True).stdout.split(b"\0") if x]
 for n in names:
  if Path(n).suffix.lower() in DENIED:raise SystemExit("Denied tracked path: "+n)
 a.output_dir.mkdir(parents=True,exist_ok=True);zpath=a.output_dir/"EtaControl_PublicSource.zip";mpath=a.output_dir/"public-source.json"
 if zpath.exists() or mpath.exists():raise SystemExit("Output already exists")
 with zipfile.ZipFile(zpath,"x",zipfile.ZIP_DEFLATED) as z:
  for n in sorted(names):z.write(ROOT/n,f"EtaControl-{commit}/{n}")
 h=hashlib.sha256(zpath.read_bytes()).hexdigest();mpath.write_text(json.dumps({"commit":commit,"package":zpath.name,"sha256":h},indent=2)+"\n")
 print("PUBLIC_COMMIT="+commit);print("PUBLIC_PACKAGE_SHA256="+h);print("GATE=ETA_PUBLIC_SOURCE_BUILD_PASS")
if __name__=="__main__":main()
