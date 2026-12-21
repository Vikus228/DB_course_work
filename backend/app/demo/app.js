const byId = (id) => document.getElementById(id);
const eventSelect = byId('event-select');
const distanceOptions = byId('distance-options');
const search = byId('search');
const statusFilter = byId('status-filter');
const dialog = byId('registration-dialog');
const form = byId('registration-form');
const firstName = byId('registration-first-name');
const lastName = byId('registration-last-name');
const email = byId('registration-email');
const submit = byId('submit-registration');
const openRegistration = byId('open-registration');
const pageSize = 8;
const number = new Intl.NumberFormat('ru-RU');
const money = new Intl.NumberFormat('ru-RU', {
  style: 'currency',
  currency: 'RUB',
  maximumFractionDigits: 2,
  minimumFractionDigits: 0,
});
const calendar = new Intl.DateTimeFormat('ru-RU', {
  day: 'numeric',
  month: 'long',
  year: 'numeric',
  timeZone: 'UTC',
});
const eventStatuses = {
  planned: 'Запланировано',
  open: 'Регистрация открыта',
  closed: 'Регистрация закрыта',
  finished: 'Завершён',
};
const registrationStatuses = {
  pending: 'Ожидает',
  confirmed: 'Подтверждена',
  cancelled: 'Отменена',
};
const paymentStatuses = {
  paid: 'Оплачено',
  failed: 'Ошибка',
  refunded: 'Возврат',
};

let eventList = [];
let event = null;
let distanceList = [];
let distance = null;
let people = [];
let newId = null;
let page = 0;
let working = null;
let saving = false;

async function request(path, options) {
  const response = await fetch(path, options);
  const type = response.headers.get('content-type') ?? '';
  const data = type.includes('application/json') ? await response.json() : null;
  if (!response.ok || data === null) {
    throw new Error(
      typeof data?.detail === 'string'
        ? data.detail
        : 'Запрос не выполнен. Попробуй ещё раз.',
    );
  }
  return data;
}

function notice(id, message) {
  const node = byId(id);
  node.textContent = message;
  node.hidden = !message;
}

function setConnection(state, label) {
  const node = byId('connection');
  node.dataset.state = state;
  node.lastElementChild.textContent = label;
}

function eventName(value) {
  return value.replace(/^City Run\s+(\d+)$/, 'Городской забег $1');
}

function lengthLabel(km) {
  return number.format(Number(km)) + ' км';
}

function duration(value) {
  if (value === null || value === undefined) return '—';
  const seconds = Math.round(Number(value));
  if (!Number.isFinite(seconds)) return String(value);
  return [
    Math.floor(seconds / 3600),
    Math.floor(seconds / 60) % 60,
    seconds % 60,
  ]
    .map((part) => String(part).padStart(2, '0'))
    .join(':');
}

function updateMetrics(stats, finance, loading = false) {
  const value = (input, format = number) =>
    loading ? '—' : format.format(input ?? 0);
  byId('metric-registrations').textContent = value(stats?.registrations_total);
  byId('metric-confirmed').textContent =
    'Подтверждено ' + value(stats?.registrations_confirmed);
  byId('metric-finishers').textContent = value(stats?.finishers_cnt);
  byId('metric-average').textContent =
    'Среднее время ' + duration(stats?.avg_finish_time);
  byId('metric-revenue').textContent = value(finance?.net_revenue, money);
  byId('metric-payments').textContent =
    'Успешные оплаты ' + value(finance?.payments_paid_cnt);
  byId('metric-refunds').textContent = value(finance?.amount_refunded, money);
  byId('metric-refund-count').textContent =
    'Возвращённые платежи ' + value(finance?.payments_refunded_cnt);
}

function showEvent(next) {
  event = next;
  byId('event-title').textContent = eventName(event.name);
  byId('event-meta').textContent =
    calendar.format(new Date(event.event_date + 'T00:00:00Z')) +
    ' · ' +
    event.location;
  const badge = byId('event-status');
  badge.hidden = false;
  badge.dataset.status = event.status;
  badge.textContent =
    event.status === 'open' && !event.registration_open
      ? 'Регистрация закрыта'
      : (eventStatuses[event.status] ?? event.status);
  byId('registration-hint').hidden = event.registration_open;
  byId('registration-hint').textContent =
    'Для подачи заявки выбери забег с открытой регистрацией.';
  openRegistration.replaceChildren(
    event.registration_open ? '+ Новая заявка' : 'Регистрация закрыта',
  );
}

function renderDistances() {
  const buttons = distanceList.map((item) => {
    const button = document.createElement('button');
    button.type = 'button';
    button.textContent = lengthLabel(item.length_km);
    button.title = item.name;
    button.setAttribute('aria-pressed', String(item.id === distance?.id));
    button.addEventListener('click', () => selectDistance(item));
    return button;
  });
  distanceOptions.replaceChildren(...buttons);
  byId('distance-time').textContent = distance
    ? 'Старт ' + distance.start_time.slice(0, 5)
    : '';
}

function badge(text, status) {
  const span = document.createElement('span');
  span.className = 'status';
  span.textContent = text;
  if (status) span.dataset.status = status;
  return span;
}

function renderRows(message = '') {
  const query = search.value.trim().toLocaleLowerCase('ru-RU');
  const filtered = people.filter(
    (row) =>
      (!statusFilter.value || row.registration_status === statusFilter.value) &&
      (!query ||
        row.full_name.toLocaleLowerCase('ru-RU').includes(query) ||
        String(row.bib_number).includes(query)),
  );
  const last = Math.max(0, Math.ceil(filtered.length / pageSize) - 1);
  page = Math.min(page, last);
  const start = page * pageSize;
  const rows = filtered.slice(start, start + pageSize).map((person) => {
    const row = document.createElement('tr');
    if (person.registration_id === newId) row.className = 'new-record';
    const cells = [
      person.bib_number,
      person.full_name,
      badge(
        registrationStatuses[person.registration_status] ??
          person.registration_status,
        person.registration_status,
      ),
      person.payment_status
        ? badge(
            paymentStatuses[person.payment_status] ?? person.payment_status,
            person.payment_status,
          )
        : '—',
      person.disqualified ? 'Дискв.' : duration(person.finish_time),
      person.place_overall ?? '—',
    ];
    cells.forEach((value, index) => {
      const cell = row.insertCell();
      if (value instanceof Node) cell.append(value);
      else cell.textContent = value;
      if (index === 4) cell.classList.add('time-value');
    });
    return row;
  });
  if (!rows.length) {
    const row = document.createElement('tr');
    const cell = row.insertCell();
    cell.colSpan = 6;
    cell.className = 'empty';
    cell.textContent =
      message ||
      (people.length
        ? 'По этим фильтрам участников нет.'
        : 'На этой дистанции пока нет заявок.');
    rows.push(row);
  }
  byId('participant-rows').replaceChildren(...rows);
  byId('entry-count').textContent = message
    ? ''
    : 'Всего заявок: ' + number.format(people.length);
  byId('page-label').textContent = filtered.length
    ? 'Показано ' +
      (start + 1) +
      '–' +
      Math.min(filtered.length, start + pageSize) +
      ' из ' +
      filtered.length
    : '';
  byId('previous').disabled = page === 0;
  byId('next').disabled = page === last;
}

async function selectDistance(item, prepared = null, controller = null) {
  if (!controller) {
    working?.abort();
    working = new AbortController();
    controller = working;
  }
  const options = { signal: controller.signal };
  distance = item;
  page = 0;
  people = [];
  renderDistances();
  updateMetrics(null, null, true);
  renderRows('Загрузка участников…');
  openRegistration.disabled = true;
  notice('page-error', '');
  try {
    const eventId = event.id;
    const financeAndStats = prepared
      ? Promise.resolve(prepared)
      : Promise.all([
          request(
            '/api/reports/distance-statistics?event_id=' + eventId,
            options,
          ),
          request('/api/reports/financial?event_id=' + eventId, options),
        ]);
    const [[stats, finance], rows] = await Promise.all([
      financeAndStats,
      request(
        '/api/reports/participants-results?event_id=' +
          eventId +
          '&distance_id=' +
          item.id,
        options,
      ),
    ]);
    if (controller.signal.aborted) return;
    people = rows.sort((a, b) => {
      if (a.registration_id === newId) return -1;
      if (b.registration_id === newId) return 1;
      return (
        (a.place_overall ?? Infinity) - (b.place_overall ?? Infinity) ||
        a.bib_number - b.bib_number
      );
    });
    updateMetrics(
      stats.find((row) => row.distance_id === item.id),
      finance.find((row) => row.distance_id === item.id),
    );
    renderRows();
    openRegistration.disabled = !event.registration_open;
  } catch (error) {
    if (controller.signal.aborted) return;
    renderRows('Не удалось загрузить участников.');
    notice(
      'page-error',
      'Не удалось получить данные дистанции. Выбери её ещё раз.',
    );
  }
}

async function selectEvent(id) {
  const next = eventList.find((item) => item.id === Number(id));
  if (!next) return;
  working?.abort();
  working = new AbortController();
  const controller = working;
  const options = { signal: controller.signal };
  showEvent(next);
  distanceList = [];
  distance = null;
  people = [];
  newId = null;
  page = 0;
  openRegistration.disabled = true;
  search.value = '';
  statusFilter.value = '';
  notice('saved-message', '');
  notice('page-error', '');
  renderDistances();
  updateMetrics(null, null, true);
  renderRows('Загрузка дистанций…');
  try {
    const [available, stats, finance] = await Promise.all([
      request('/api/events/' + next.id + '/distances', options),
      request('/api/reports/distance-statistics?event_id=' + next.id, options),
      request('/api/reports/financial?event_id=' + next.id, options),
    ]);
    if (controller.signal.aborted) return;
    distanceList = available;
    if (!available.length) {
      renderRows('К мероприятию ещё не добавлены дистанции.');
      return;
    }
    const selected = stats.reduce(
      (best, row) =>
        !best || row.finishers_cnt > best.finishers_cnt ? row : best,
      null,
    );
    await selectDistance(
      available.find((item) => item.id === selected?.distance_id) ??
        available[0],
      [stats, finance],
      controller,
    );
  } catch (error) {
    if (controller.signal.aborted) return;
    renderRows('Не удалось загрузить дистанции.');
    notice(
      'page-error',
      'Не удалось получить данные забега. Выбери мероприятие ещё раз.',
    );
  }
}

function showRegistration() {
  if (!event.registration_open || !distance) return;
  form.reset();
  notice('form-error', '');
  byId('dialog-context').textContent =
    eventName(event.name) + ' · ' + lengthLabel(distance.length_km);
  submit.disabled = false;
  dialog.showModal();
}

function registrationError(detail) {
  const messages = {
    registration_closed:
      'Регистрация на этот забег закрыта. Выбери другое мероприятие.',
    duplicate_registration:
      'На этот email уже подана заявка на выбранную дистанцию.',
    email_name_mismatch:
      'Этот email уже связан с другим именем. Проверь имя, фамилию и email.',
    email_ambiguous:
      'В базе несколько профилей с этим email. Для заявки используй другой адрес.',
    invalid_event_distance: 'Выбранная дистанция не относится к этому забегу.',
    bib_number_exhausted: 'Свободный стартовый номер не найден.',
  };
  return (
    messages[detail] ??
    'Не удалось сохранить заявку. Проверь данные и попробуй ещё раз.'
  );
}

form.addEventListener('submit', async (eventSubmit) => {
  eventSubmit.preventDefault();
  notice('form-error', '');
  submit.disabled = true;
  saving = true;
  byId('close-registration').disabled = true;
  byId('cancel-registration').disabled = true;
  submit.textContent = 'Сохранение…';
  try {
    const record = await request('/api/demo/registrations', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        event_id: event.id,
        distance_id: distance.id,
        first_name: firstName.value.trim(),
        last_name: lastName.value.trim(),
        email: email.value.trim(),
      }),
    });
    newId = record.id;
    search.value = '';
    statusFilter.value = '';
    dialog.close();
    notice(
      'saved-message',
      'Заявка № ' +
        record.bib_number +
        ' сохранена. Запись выделена в таблице.',
    );
    await selectDistance(distance);
  } catch (error) {
    notice('form-error', registrationError(error.message));
  } finally {
    saving = false;
    byId('close-registration').disabled = false;
    byId('cancel-registration').disabled = false;
    submit.disabled = false;
    submit.textContent = 'Создать заявку';
  }
});

dialog.addEventListener('cancel', (cancel) => {
  if (saving) cancel.preventDefault();
});

eventSelect.addEventListener('change', () => selectEvent(eventSelect.value));
openRegistration.addEventListener('click', showRegistration);
byId('close-registration').addEventListener('click', () => dialog.close());
byId('cancel-registration').addEventListener('click', () => dialog.close());
search.addEventListener('input', () => {
  page = 0;
  renderRows();
});
statusFilter.addEventListener('change', () => {
  page = 0;
  renderRows();
});
byId('previous').addEventListener('click', () => {
  page -= 1;
  renderRows();
});
byId('next').addEventListener('click', () => {
  page += 1;
  renderRows();
});

try {
  const [, events] = await Promise.all([
    request('/db-health'),
    request('/api/demo/events'),
  ]);
  setConnection('ok', 'База подключена');
  eventList = events;
  if (events.length) {
    const groups = [
      {
        label: 'Регистрация открыта',
        events: events.filter((item) => item.registration_open),
      },
      {
        label: 'Регистрация закрыта',
        events: events.filter((item) => !item.registration_open),
      },
    ];
    eventSelect.replaceChildren(
      ...groups
        .filter((group) => group.events.length)
        .map((group) => {
          const options = document.createElement('optgroup');
          options.label = group.label;
          options.append(
            ...group.events.map(
              (item) =>
                new Option(
                  eventName(item.name) + ' · ' + item.location,
                  item.id,
                ),
            ),
          );
          return options;
        }),
    );
    eventSelect.disabled = false;
    const initial =
      events.findLast((item) => item.status === 'finished') ?? events[0];
    eventSelect.value = initial.id;
    await selectEvent(initial.id);
  } else {
    eventSelect.replaceChildren(new Option('Нет мероприятий', ''));
    renderRows('Запусти учебное наполнение из README, чтобы открыть забеги.');
  }
} catch (error) {
  setConnection('error', 'База недоступна');
  notice(
    'page-error',
    'Не удалось подключиться к базе данных. Проверь, запущен ли PostgreSQL, и обнови страницу.',
  );
  renderRows('Данные пока недоступны.');
}
