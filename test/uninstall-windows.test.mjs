// Lance test/uninstall-windows.test.ps1 via powershell.exe (Windows ou WSL). Usage : node test/uninstall-windows.test.mjs
// Le harnais ne teste QUE install/uninstall-windows.ps1 (aucun argument ne permet de viser un autre script).
// SECURITE : l'environnement du processus PowerShell est verrouille des le lancement : LOCALAPPDATA/APPDATA
// factices, WIZZ_NO_PROCESS=1, WIZZ_NO_NETWORK=1. Le .ps1 reverrouille ensuite lui-meme tout cela avant toute
// chose (et pose son PROPRE stub piege : il n'y en a donc pas ici, il aurait ete ecrase ; le desinstalleur n'utilise aucun bdcli). HTTPS_PROXY & co ne
// protegent pas Windows PowerShell 5.1 : la protection reseau est celle du .ps1 (proxy .NET mort, Invoke-WebRequest
// neutralise, WIZZ_NO_NETWORK). Le vrai Discord n'est jamais vise.
import { spawnSync, execFileSync } from "node:child_process";
import { mkdirSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

if (process.argv.length > 2) {
  console.log("Aucun argument accepte : le harnais teste uniquement install/uninstall-windows.ps1.");
  process.exit(1);
}

const root = dirname(fileURLToPath(import.meta.url));
const isWin = process.platform === "win32";
const toWin = (p) => (isWin ? p : execFileSync("wslpath", ["-w", p]).toString().trim());
const probe = spawnSync("powershell.exe", ["-NoProfile", "-Command", "exit 0"], { stdio: "ignore", cwd: isWin ? undefined : "/mnt/c" });
if (probe.error || probe.status !== 0) {
  console.log("powershell.exe indisponible : tests NON executes.");
  process.exit(2);
}

// Arborescence factice NEUVE (le .ps1 en cree une autre, plus complete, avec marqueurs .wizz-fake-root).
const fake = mkdtempSync(join(tmpdir(), "wizz-testenv-"));
const fakeLocal = join(fake, "Local");
const fakeRoam = join(fake, "Roaming");
mkdirSync(fakeLocal, { recursive: true });
mkdirSync(fakeRoam, { recursive: true });

const protect = {
  LOCALAPPDATA: toWin(fakeLocal),
  APPDATA: toWin(fakeRoam),
  WIZZ_NO_PROCESS: "1",
  WIZZ_NO_NETWORK: "1",
};
// WSLENV : sous WSL, seules les variables listees traversent vers powershell.exe (valeurs deja au format Windows).
const env = {
  ...process.env,
  ...protect,
  WSLENV: [process.env.WSLENV, ...Object.keys(protect)].filter(Boolean).join(":"),
};

const args = ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", toWin(join(root, "uninstall-windows.test.ps1"))];
const r = spawnSync("powershell.exe", args, { stdio: "inherit", env, cwd: isWin ? undefined : "/mnt/c" });

const status = r.status ?? 1;
rmSync(fake, { recursive: true, force: true });
process.exit(status);
