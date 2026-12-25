'use strict';
const find = selector => document.querySelector(selector);
const cards = [...document.querySelectorAll('.extension')];
const filters = [...document.querySelectorAll('.filters button')];
const query = find('#q');
let category = '';
function filter() {
  const term = query.value.trim().toLowerCase();
  let count = 0;
  for (const card of cards) {
    const text = card.dataset.id + ' ' + card.textContent;
    card.hidden = (category !== '' && category !== card.dataset.type) || !text.toLowerCase().includes(term);
    if (!card.hidden) count++;
  }
  for (const button of filters) button.setAttribute('aria-pressed', String(button.dataset.type === category));
  find('#total').textContent = count === 1 ? '1 extensión' : count + ' extensiones';
  find('#empty').hidden = count !== 0;
}
for (const button of filters) button.onclick = () => {
  category = button.dataset.type;
  filter();
};
query.oninput = filter;
document.addEventListener('keydown', event => {
  if (event.key === '/' && !event.ctrlKey && !event.metaKey && !event.altKey && event.target.tagName !== 'INPUT') {
    event.preventDefault();
    query.focus();
  }
});
find('#empty button').onclick = () => {
  category = query.value = '';
  filter();
  query.focus();
};
const notice = find('#notice');
let timeout;
function notify(message) {
  clearTimeout(timeout);
  notice.hidden = false;
  find('#notice span').textContent = message;
  timeout = setTimeout(() => { notice.hidden = true; }, 7000);
}
find('#help').onclick = find('#notice button').onclick = () => {
  notice.hidden = true;
  find('#instructions').open = true;
  find('#instructions summary').focus();
  find('#instructions').scrollIntoView({ block: 'center' });
};
for (const button of document.querySelectorAll('[data-url]')) {
  button.onclick = async () => {
    try {
      await navigator.clipboard.writeText(button.dataset.url);
      find('#manual').hidden = true;
      notify('Enlace copiado. Pégalo en Eri.');
    } catch {
      find('#manual').hidden = false;
      const field = find('#manual input');
      field.value = button.dataset.url;
      field.focus();
      field.select();
    }
  };
}
for (const link of document.querySelectorAll('a[href^="sameeri:"]')) {
  link.onclick = () => notify('Confirma en Eri. ¿No se abrió?');
}
filter();
