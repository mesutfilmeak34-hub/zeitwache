// Zeitwache: Spruchseite im Browser. Der erste Spruch steht schon in der Seite,
// danach kommt alle 12 Sekunden ein neuer.

const FARBEN = ['#f5a524', '#ff6b5b', '#2dd4bf', '#8b5cf6', '#38bdf8', '#a3e635', '#fb7185'];
const TAKT = 12000;

const spruchFeld = document.getElementById('spruch');
const k = new URLSearchParams(location.search).get('k');
let farbe = Math.floor(Math.random() * FARBEN.length);
let uhr;

function farbeWechseln() {
  farbe = (farbe + 1) % FARBEN.length;
  document.documentElement.style.setProperty('--farbe', FARBEN[farbe]);
}

async function zeigen() {
  let text;
  try { text = (await (await fetch('/api/spruch')).json()).text; } catch { return; }
  spruchFeld.classList.add('weg');
  await new Promise(r => setTimeout(r, 450));
  farbeWechseln();
  spruchFeld.textContent = text;
  spruchFeld.classList.remove('weg');
}

function uhrStarten() {
  clearInterval(uhr);
  uhr = setInterval(() => { if (!document.hidden) zeigen(); }, TAKT);
}

document.getElementById('neu').addEventListener('click', () => {
  zeigen();
  uhrStarten();
});

// Eine Seite darf ihren eigenen Tab nicht schließen, darum macht das die App.
document.getElementById('zu').addEventListener('click', async () => {
  try {
    const r = await fetch('/api/tabzu', {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-zeitwache': '1' },
      body: JSON.stringify({ k }),
    });
    if ((await r.json()).ok) return;
  } catch {}
  window.close();
});

farbeWechseln();
uhrStarten();
