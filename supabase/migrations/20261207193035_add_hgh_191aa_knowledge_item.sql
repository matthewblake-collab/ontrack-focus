-- Adds HGH 191AA (somatropin) to the knowledge library, plus two names for the
-- add-supplement type-ahead. Requested by Matt 2026-12-08. Safe to run twice.
-- APPLIED to project wqkisslixduowewuaiae on 2026-12-08 (migration 20261207193035).

insert into public.knowledge_items
  (category, title, subtitle, description, benefits, dosage, duration, difficulty, tags, sources, is_published)
select
  'Supplements',
  'HGH 191AA (Somatropin)',
  'Human Growth Hormone',
  $t$HGH 191AA is recombinant human growth hormone (somatropin): a lab-made copy of the 191 amino acid hormone your pituitary gland releases naturally. "191AA" means the full, correct sequence, as opposed to the older 192 amino acid version (somatrem). Unlike the GH-releasing peptides in this library (CJC-1295, Ipamorelin, Sermorelin), which prompt your own pituitary to release growth hormone in pulses, HGH is the hormone itself. It acts directly and through IGF-1 made in the liver, and it turns down your own natural production while you take it. It is an approved prescription medicine for diagnosed growth hormone deficiency and a small number of other conditions. In Australia it is a Schedule 4 prescription-only medicine, and it is banned in sport at all times under the WADA code.$t$,
  array[
    $t$Restores growth hormone and IGF-1 to normal levels in diagnosed deficiency$t$,
    $t$Increases lean mass and reduces body fat, especially visceral fat, in GH-deficient adults$t$,
    $t$Improves bone mineral density with long-term treatment in deficiency$t$,
    $t$Can improve exercise capacity and quality of life in GH-deficient adults$t$,
    $t$Increases collagen synthesis in tendon and connective tissue$t$,
    $t$In healthy adults: a small lean mass gain, much of it fluid, with no proven strength or performance benefit$t$
  ],
  $t$Prescription only. The dose is set by the treating doctor and adjusted to IGF-1 blood tests. Approved adult starting dose for growth hormone deficiency: 0.15–0.3mg per day by subcutaneous injection (roughly 0.45–0.9 IU; 1mg is about 3 IU), raised in steps of 0.1–0.2mg every 1–2 months, with lower doses for older adults. Usually injected in the evening. Doses above medical replacement bring more side effects: fluid retention, joint pain, carpal tunnel symptoms and raised blood sugar. Must not be used with active cancer. For informational purposes only — consult a physician before use.$t$,
  $t$Ongoing under medical supervision, with regular IGF-1 blood tests.$t$,
  'Advanced',
  array['HGH', 'GH', 'growth hormone', 'somatropin', '191AA', 'GH 191AA', 'IGF-1', 'body composition', 'recovery', 'prescription only'],
  array[
    'Molitch ME et al. (2011) J Clin Endocrinol Metab',
    'Liu H et al. (2008) Ann Intern Med',
    'Liu H et al. (2007) Ann Intern Med'
  ],
  true
where not exists (
  select 1 from public.knowledge_items where title = 'HGH 191AA (Somatropin)'
);

insert into public.supplement_types (name, is_global)
values ('HGH 191AA', true), ('GH 191AA', true)
on conflict (name) do nothing;
