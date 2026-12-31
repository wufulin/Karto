const root = document.documentElement;
const language = document.querySelector('#language');
const trigger = language.querySelector('summary');
const choices = [...language.querySelectorAll('a')];

function syncLanguage() {
  for (const choice of choices) {
    if (choice.lang === root.lang) choice.setAttribute('aria-current', 'true');
    else choice.removeAttribute('aria-current');
  }
  const separator = root.lang.startsWith('zh') || root.lang === 'ja' ? '' : ' ';
  const title = document.querySelector('h1').innerText.replace('\n', separator);
  document.title = 'Karto — ' + title;
  document.querySelector('meta[name="description"]').content = document.querySelector('.lead').innerText.replace('\n', '');
  const guide = root.lang.startsWith('zh') ? 'README.md' : 'README.en.md';
  document.querySelector('.guide').href = 'https://github.com/wufulin/Karto/blob/main/' + guide;
}

function closeLanguages() {
  language.open = false;
  trigger.focus({preventScroll: true});
}

syncLanguage();
for (const choice of choices) {
  choice.addEventListener('click', event => {
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    const url = new URL(location.href);
    url.searchParams.set('lang', new URL(choice.href).searchParams.get('lang'));
    history.replaceState(null, '', url);
    root.lang = choice.lang;
    syncLanguage();
    closeLanguages();
  });
}
language.addEventListener('keydown', event => {
  if (event.key === 'Escape' && language.open) closeLanguages();
  if (event.key !== 'ArrowUp' && event.key !== 'ArrowDown') return;
  event.preventDefault();
  language.open = true;
  const step = event.key === 'ArrowDown' ? 1 : -1;
  if (event.target === trigger) choices.at(step === 1 ? 0 : -1).focus();
  else choices[(choices.indexOf(event.target) + step + choices.length) % choices.length].focus();
});
for (const type of ['click', 'focusin']) {
  document.addEventListener(type, event => {
    if (!language.contains(event.target)) language.open = false;
  });
}

const dialog = document.querySelector('dialog');
const gallery = document.querySelector('.gallery');
const deck = gallery.querySelector('.deck');
const covers = [...deck.querySelectorAll('.cart')];
const dots = gallery.querySelectorAll('.progress i');
const current = gallery.querySelector('#current');
let selected = 0;

function showCover(index) {
  selected = (index + covers.length) % covers.length;
  root.dataset.art = covers[selected].dataset.art;
  covers.forEach((cover, i) => {
    const offset = (i - selected + covers.length) % covers.length;
    cover.dataset.position = ['center', 'right', 'left'][offset];
    cover.setAttribute('aria-pressed', i === selected);
    dots[i].classList.toggle('active', i === selected);
  });
  current.textContent = covers[selected].textContent.trim() + ' · ' + (selected + 1) + ' / ' + covers.length;
}

showCover(0);
let swiped = false;
covers.forEach((cover, index) => {
  cover.addEventListener('click', event => {
    if (swiped && event.detail) return;
    showCover(index === selected ? selected + 1 : index);
  });
});
gallery.querySelector('#prev').addEventListener('click', () => showCover(selected - 1));
gallery.querySelector('#next').addEventListener('click', () => showCover(selected + 1));
document.addEventListener('keydown', event => {
  if (dialog.open || language.open || event.altKey || event.ctrlKey || event.metaKey) return;
  if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return;
  event.preventDefault();
  showCover(selected + (event.key === 'ArrowLeft' ? -1 : 1));
  if (deck.contains(event.target)) covers[selected].focus({preventScroll: true});
});

let gesture;
deck.addEventListener('pointerdown', event => {
  if (event.isPrimary && event.button === 0) {
    swiped = false;
    gesture = {id: event.pointerId, x: event.clientX, y: event.clientY};
    event.target.setPointerCapture(event.pointerId);
  }
});
deck.addEventListener('pointercancel', () => { gesture = null; });
deck.addEventListener('pointerup', event => {
  if (gesture?.id !== event.pointerId) return;
  const dx = event.clientX - gesture.x;
  const dy = event.clientY - gesture.y;
  gesture = null;
  if (Math.abs(dx) > 34 && Math.abs(dx) > Math.abs(dy)) {
    // Ignore the synthetic click after a drag, but allow keyboard activation.
    swiped = true;
    showCover(selected + (dx > 0 ? -1 : 1));
  }
});

document.querySelector('#get').addEventListener('click', event => {
  if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
  event.preventDefault();
  dialog.showModal();
});
dialog.addEventListener('click', event => {
  if (event.target !== dialog) return;
  const box = dialog.getBoundingClientRect();
  if (event.clientX < box.left || event.clientX > box.right ||
      event.clientY < box.top || event.clientY > box.bottom) dialog.close();
});
