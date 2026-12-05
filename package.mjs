import { execFileSync, spawnSync } from "node:child_process";
import { copyFileSync, mkdirSync, rmSync, chmodSync, existsSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = dirname(fileURLToPath(import.meta.url));
const p = (...a) => join(root, ...a);

// 1) Build (même méthode que test/smoke.mjs)
execFileSync(process.execPath, [p("build.mjs")], { stdio: "inherit" });

// 2) Assemblage
const out = p("release");
const dir = p("release/Wizz-installateur");
rmSync(dir, { recursive: true, force: true });
rmSync(p("release/Wizz-installateur.zip"), { force: true });
mkdirSync(dir, { recursive: true });

copyFileSync(p("dist/Wizz.plugin.js"), join(dir, "Wizz.plugin.js"));
// Contenu de l'archive : la fenetre (Wizz-Installateur.bat + Wizz-Installateur.vbs + wizz-installer-gui.ps1), les deux moteurs
// (install-windows.ps1, uninstall-windows.ps1), les reperes console (install-windows.bat, desinstaller-windows.bat),
// le lanceur macOS (Wizz-Mac.command + wizz-mac-install.sh + wizz-mac-uninstall.sh), le repli macOS
// install-mac.command (simple copie du plugin) et la notice. Les .command et .sh sont executables (755).
const installFiles = [
  "Wizz-Installateur.bat",
  "Wizz-Installateur.vbs",
  "wizz-installer-gui.ps1",
  "install-windows.bat",
  "install-windows.ps1",
  "desinstaller-windows.bat",
  "uninstall-windows.ps1",
  "Wizz-Mac.command",
  "wizz-mac-install.sh",
  "wizz-mac-uninstall.sh",
  "install-mac.command",
  "LISEZ-MOI.txt",
];
const isExec = (f) => f.endsWith(".command") || f.endsWith(".sh");
for (const f of installFiles) {
  copyFileSync(p("install", f), join(dir, f));
  chmodSync(join(dir, f), isExec(f) ? 0o755 : 0o644);
}
chmodSync(join(dir, "Wizz.plugin.js"), 0o644);
copyFileSync(p("dist/Wizz.plugin.js"), join(out, "Wizz.plugin.js"));
console.log("Dossier prêt : release/Wizz-installateur/");
console.log("Fichier seul : release/Wizz.plugin.js");

// 3) Zip (zip -X conserve le mode 755 des .command et .sh)
const files = ["Wizz.plugin.js", ...installFiles];
const probe = spawnSync("zip", ["-v"], { stdio: "ignore" });
if (probe.error || probe.status !== 0) {
  console.log("Commande `zip` indisponible : zippe à la main le CONTENU de release/Wizz-installateur/ (" + files.length + " fichiers).");
  console.log("Attention : sous Windows, le zip perd le bit exécutable des .command et .sh (voir LISEZ-MOI.txt).");
} else {
  execFileSync("zip", ["-X", "-q", "../Wizz-installateur.zip", ...files], { cwd: dir, stdio: "inherit" });
  console.log("Zip créé : release/Wizz-installateur.zip");
}
