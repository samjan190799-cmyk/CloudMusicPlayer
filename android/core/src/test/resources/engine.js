// Исполнитель JavaScript для проверок: команды приходят строками JSON
const vm = require('vm');
const context = vm.createContext({});
require('readline').createInterface({ input: process.stdin }).on('line', (line) => {
  const { op, name, value } = JSON.parse(line);
  let answer = { ok: true };
  try {
    if (op === 'set') context[name] = value;
    else { const result = vm.runInContext(value, context); answer.value = result === undefined || result === null ? null : String(result); }
  } catch (error) { answer = { ok: false, value: String(error) }; }
  process.stdout.write(JSON.stringify(answer) + '\n');
});
