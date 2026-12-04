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
for (const f of ["install-windows.bat", "install-mac.command", "LISEZ-MOI.txt"]) {
  copyFileSync(p("install", f), join(dir, f));
}
chmodSync(join(dir, "install-mac.command"), 0o755);
chmodSync(join(dir, "install-windows.bat"), 0o644);
chmodSync(join(dir, "LISEZ-MOI.txt"), 0o644);
chmodSync(join(dir, "Wizz.plugin.js"), 0o644);
copyFileSync(p("dist/Wizz.plugin.js"), join(out, "Wizz.plugin.js"));
console.log("Dossier prêt : release/Wizz-installateur/");
console.log("Fichier seul : release/Wizz.plugin.js");

// 3) Zip (zip -X conserve le mode 755 de install-mac.command)
const files = ["Wizz.plugin.js", "install-windows.bat", "install-mac.command", "LISEZ-MOI.txt"];
const probe = spawnSync("zip", ["-v"], { stdio: "ignore" });
if (probe.error || probe.status !== 0) {
  console.log("Commande `zip` indisponible : zippe à la main le CONTENU de release/Wizz-installateur/ (4 fichiers).");
  console.log("Attention : sous Windows, le zip perd le bit exécutable de install-mac.command (voir LISEZ-MOI.txt).");
} else {
  execFileSync("zip", ["-X", "-q", "../Wizz-installateur.zip", ...files], { cwd: dir, stdio: "inherit" });
  console.log("Zip créé : release/Wizz-installateur.zip");
}
