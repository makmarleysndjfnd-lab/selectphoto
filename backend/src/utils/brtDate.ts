/**
 * Utilitário canônico de datas e limites diários no fuso America/Sao_Paulo (BRT, UTC-03:00).
 * Evita deslocamentos causados por servidores em UTC (ex.: virada do dia às 21:00 BRT).
 */

const BRT_DATE_FORMATTER = new Intl.DateTimeFormat('en-CA', {
  timeZone: 'America/Sao_Paulo',
  year: 'numeric',
  month: '2-digit',
  day: '2-digit',
});

/**
 * Retorna a data de calendário no formato YYYY-MM-DD em America/Sao_Paulo.
 */
export function getBrtDateString(input: Date | string = new Date()): string {
  const d = input instanceof Date ? input : new Date(input);
  if (isNaN(d.getTime())) {
    return BRT_DATE_FORMATTER.format(new Date());
  }
  return BRT_DATE_FORMATTER.format(d);
}

/**
 * Converte uma data para o início do dia em America/Sao_Paulo (00:00:00.000-03:00 = 03:00:00.000Z).
 */
export function toBrtStartOfDay(input: Date | string): Date {
  if (typeof input === 'string') {
    const trimmed = input.trim();
    const dateOnlyMatch = trimmed.match(/^(\d{4})-(\d{2})-(\d{2})(?:T00:00:00(?:\.0+)?Z?)?$/);
    if (dateOnlyMatch) {
      return new Date(`${dateOnlyMatch[1]}-${dateOnlyMatch[2]}-${dateOnlyMatch[3]}T00:00:00.000-03:00`);
    }
  }
  const d = input instanceof Date ? input : new Date(input);
  if (isNaN(d.getTime())) return d;
  const ymd = BRT_DATE_FORMATTER.format(d);
  return new Date(`${ymd}T00:00:00.000-03:00`);
}

/**
 * Converte uma data para o fim do dia em America/Sao_Paulo (23:59:59.999-03:00 = dia seguinte 02:59:59.999Z).
 */
export function toBrtEndOfDay(input: Date | string): Date {
  if (typeof input === 'string') {
    const trimmed = input.trim();
    const dateOnlyMatch = trimmed.match(/^(\d{4})-(\d{2})-(\d{2})(?:T00:00:00(?:\.0+)?Z?)?$/);
    if (dateOnlyMatch) {
      return new Date(`${dateOnlyMatch[1]}-${dateOnlyMatch[2]}-${dateOnlyMatch[3]}T23:59:59.999-03:00`);
    }
  }
  const d = input instanceof Date ? input : new Date(input);
  if (isNaN(d.getTime())) return d;
  const ymd = BRT_DATE_FORMATTER.format(d);
  return new Date(`${ymd}T23:59:59.999-03:00`);
}

/**
 * Retorna o intervalo [start, end] de um mês de calendário (month 1..12) em America/Sao_Paulo.
 */
export function getBrtMonthRange(year: number, month: number): { start: Date; end: Date } {
  const mm = String(month).padStart(2, '0');
  const lastDay = new Date(Date.UTC(year, month, 0)).getUTCDate();
  const dd = String(lastDay).padStart(2, '0');
  return {
    start: new Date(`${year}-${mm}-01T00:00:00.000-03:00`),
    end: new Date(`${year}-${mm}-${dd}T23:59:59.999-03:00`),
  };
}
