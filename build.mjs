import { readFileSync, writeFileSync, mkdirSync, existsSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = dirname(fileURLToPath(import.meta.url));
const read = (p) => readFileSync(join(root, p), "utf8").replace(/\r\n?/g, "\n");

const meta = read("src/meta.txt").trimEnd();
const css = read("src/style.css");
let plugin = read("src/plugin.js");

const sendButton = read("src/sendbutton.js").trimEnd();
if (!plugin.includes("/*@SENDBUTTON*/\n")) throw new Error("marqueur introuvable : /*@SENDBUTTON*/");
plugin = plugin.replace("/*@SENDBUTTON*/\n", () => sendButton + "\n\n");

const mp3 = join(root, "assets/wizz.mp3");
let sound = "null";
if (existsSync(mp3)) {
  sound = JSON.stringify("data:audio/mpeg;base64," + readFileSync(mp3).toString("base64"));
  console.log("assets/wizz.mp3 intégré");
} else {
  console.log("assets/wizz.mp3 absent : son non intégré");
}

const sub = (src, marker, fallback, value) => {
  if (!src.includes(marker + " " + fallback)) throw new Error("marqueur introuvable : " + marker);
  return src.replace(marker + " " + fallback, () => value);
};
plugin = sub(plugin, "/*@CSS*/", '""', JSON.stringify(css));
plugin = sub(plugin, "/*@SOUND*/", "null", sound);

mkdirSync(join(root, "dist"), { recursive: true });
writeFileSync(join(root, "dist/Wizz.plugin.js"), meta + "\n\n" + plugin);
console.log("dist/Wizz.plugin.js généré");
