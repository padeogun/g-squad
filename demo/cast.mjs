// The made-up leaders of the demo copy, one per role, in the order of the demo bar.
// Every name is invented. `sampleRole` is the role set the sample-data script gives; the
// Operations Lead comes first in the build because the sample Sundays belong to that role.
const id = (n) => `00000000-0000-0000-0000-0000000000${String(n).padStart(2, '0')}`;
export const CAST = [
  { key: 'ops', id: id(1), role: 'Operations Lead', name: 'Grace Okafor', sampleRole: 'operations_lead' },
  { key: 'coord', id: id(2), role: 'G-Squad Coordinator', name: 'Daniel Mensah', sampleRole: 'gsquad_coordinator' },
  { key: 'rp', id: id(3), role: 'Resident Pastor', name: 'Pastor Simon Adeleke', sampleRole: 'resident_pastor' },
  { key: 'tl', id: id(4), role: 'Team Lead', name: 'Ruth Bankole', sampleRole: 'team_lead' },
  { key: 'deputy', id: id(5), role: 'Deputy Team Lead', name: 'Tobi Lawal', sampleRole: 'deputy_team_lead' },
  { key: 'ph', id: id(6), role: 'Purpose Head', name: 'Esther Nwosu', sampleRole: 'purpose_head' },
  { key: 'teci', id: id(7), role: 'TECi Coordinator', name: 'Kemi Bello', sampleRole: 'teci_coordinator' },
  { key: 'pastoral', id: id(8), role: 'Pastoral Lead', name: 'Joy Eze', sampleRole: 'pastoral_lead' },
  { key: 'editor', id: id(9), role: 'Newsletter Editor', name: 'Peter Osei', sampleRole: 'newsletter_editor' },
  { key: 'finance', id: id(10), role: 'Finance', name: 'Mary Johnson', sampleRole: 'finance' },
  { key: 'safe', id: id(11), role: 'Safeguarding Lead', name: 'Naomi Clarke', sampleRole: 'safeguarding_lead' },
];
