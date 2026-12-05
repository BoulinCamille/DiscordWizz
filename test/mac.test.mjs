// Lance test/mac.test.sh (bash) sur des arborescences factices. Usage : node test/mac.test.mjs
// Le harnais ne teste QUE install/wizz-mac-install.sh, install/wizz-mac-uninstall.sh et install/Wizz-Mac.command
// (aucun argument ne permet de viser un autre script). SECURITE : l'environnement est verrouille par le .sh lui-meme
// (env -i pour chaque moteur, HOME / TMPDIR / WIZZ_* factices, WIZZ_NO_PROCESS=1, WIZZ_NO_NETWORK=1, stubs pieges).
// Windows natif : non supporte (code 2) ; sous WSL, Linux et macOS : bash et perl sont requis.
import { spawnSync } from "node:child_process";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

if (process.argv.length > 2) {
  console.log("Aucun argument accepte : le harnais teste uniquement les scripts macOS de install/.");
  process.exit(1);
}
if (process.platform === "win32") {
  console.log("Tests macOS non executes sous Windows natif (lance-les sous WSL, Linux ou macOS).");
  process.exit(2);
}
const root = dirname(fileURLToPath(import.meta.url));
const probes = [["bash", ["-c", "exit 0"]], ["perl", ["-e", "1"]]];
for (const [tool, args] of probes) {
  const probe = spawnSync(tool, args, { stdio: "ignore" });
  if (probe.error || probe.status !== 0) {
    console.log(`${tool} indisponible : tests NON executes.`);
    process.exit(2);
  }
}
const r = spawnSync("bash", [join(root, "mac.test.sh")], { stdio: "inherit" });
process.exit(r.status ?? 1);
