import fs from 'node:fs';
import { additions } from '../src/planning/catalog.ts';
const seed = fs.readFileSync('supabase/migrations/20261205181448_002_aggregates_measures_seed.sql', 'utf8').split('INSERT INTO measures')[1];
const legacy = seed.split('\n').filter((l) => l.startsWith("('")).map((line, index) => {
  const [title, description, level, category, effort_time, effort_cost, effort_responsibility, success_metric] =
    [...line.matchAll(/'((?:''|[^'])*)'/g)].map((m) => m[1].replaceAll("''", "'"));
  const outcomes = [
    'Mitarbeitende, die Pausen tatsächlich wahrnehmen können (%)',
    'Mitarbeitende, die ihre Arbeitsplatzeinstellung als passend bewerten (%)',
    'Befragte mit ausreichend ungestörter Arbeitszeit (%)',
    'Befragte mit verbesserter Zusammenarbeit (%)',
    'Befragte mit bewältigbarer Arbeitsmenge (%)',
    'Mitarbeitende mit passender Arbeitsplatzeinstellung (%)',
    'Befragte, die Rückmeldungen als hilfreich bewerten (%)',
    'Mitarbeitende mit als planbar erlebter Arbeitszeit (%)',
    'Befragte mit klaren Zuständigkeiten (%)',
    'Vereinbarte Rückkehrschritte fristgerecht umgesetzt (%)',
    'Vereinbarte Arbeitsplatzanpassungen fristgerecht umgesetzt (%)',
    'Befragte, die den vertraulichen Beratungszugang kennen (%)',
  ];
  const hours = [2, 4, 1, 4, 6, 5, 6, 20, 12, 5, 4, 6][index];
  const external = [0, 0, 0, 1500, 800, 1200, 4000, 0, 0, 0, 300, 0][index];
  return {
    id: '39061621-3204-43ad-8c41-' + String(index + 1).padStart(12, '0'),
    title, description, level, category, effort_time, effort_cost, effort_responsibility, success_metric,
    design: { setting: 'Alle Branchen', steps: ['Ausgangslage und Zuständigkeit klären', 'Massnahme im betroffenen Bereich umsetzen', 'Messung mit dem Bereich auswerten'],
      delivery: success_metric, outcome: outcomes[index], unit: '%', source: 'Aggregierte Prozessdaten oder Team-Befragung', interval: 'Monatlich',
      target: 75, hours, external, recurring: 0 },
  };
});
const escaped = (value) => "'" + String(value).replaceAll("'", "''") + "'";
const sql = [
  '-- Baseline catalogue measurements plus new intervention templates.',
  ...legacy.map((r) => 'UPDATE measures SET design = ' + escaped(JSON.stringify(r.design)) + '::jsonb WHERE title = ' + escaped(r.title) + ';'),
  'INSERT INTO measures (id,title,description,level,category,effort_time,effort_cost,effort_responsibility,success_metric,design) VALUES',
  additions.map((r) => '(' + [r.id,r.title,r.description,r.level,r.category,r.effort_time,r.effort_cost,r.effort_responsibility,r.success_metric,JSON.stringify(r.design)].map(escaped).join(',') + ')').join(',\n'),
  'ON CONFLICT (id) DO NOTHING;','',
].join('\n');
fs.writeFileSync('supabase/migrations/20261206000100_009_measure_catalog.sql', sql);
fs.writeFileSync('src/planning/legacyDemo.json', JSON.stringify(legacy,null,2)+'\n');
