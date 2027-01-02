// The running order of the demo. Each step says who you are being and which page opens; the
// demo bar and the presenter's script use the same step numbers. Keep the two in step.
const EVENT = '/projects/d0000000-0000-4000-8000-000000000001'; // made in demo/prep.sql
export const STORY = [
  {
    title: '1. The Resident Pastor’s view (10 min)',
    steps: [
      { id: '1.1', title: 'The church at a glance', role: 'rp', path: '/' },
      { id: '1.2', title: 'What needs a decision', role: 'rp', path: '/attention' },
      { id: '1.3', title: 'Church goals', role: 'rp', path: '/goals' },
    ],
  },
  {
    title: '2. A Sunday (20 min)',
    steps: [
      { id: '2.1', title: 'What the team needs this Sunday', role: 'tl', path: '/sundays' },
      { id: '2.2', title: 'Fill the rota', role: 'tl', path: '/rota' },
      { id: '2.3', title: 'Check in who served', role: 'tl', path: '/check-in' },
      { id: '2.4', title: 'Service attendance', role: 'ops', path: '/attendance' },
      { id: '2.5', title: 'The whole Sunday', role: 'ops', path: '/sundays' },
    ],
  },
  {
    title: '3. Caring for people (20 min)',
    steps: [
      { id: '3.1', title: 'Team Lead books time off', role: 'tl', path: '/absences' },
      { id: '3.2', title: 'Purpose Head approves it', role: 'ph', path: '/attention' },
      { id: '3.3', title: 'Deputy covers', role: 'deputy', path: '/absences' },
      { id: '3.4', title: 'A one-to-one', role: 'tl', path: '/one-to-ones' },
      { id: '3.5', title: 'Pastoral care', role: 'pastoral', path: '/pastoral-care' },
    ],
  },
  {
    title: '4. A project, from idea to approval (20 min)',
    steps: [
      { id: '4.1', title: 'Team Lead submits it', role: 'tl', path: EVENT },
      { id: '4.2', title: 'Finance decides the budget', role: 'finance', path: EVENT },
      { id: '4.3', title: 'Purpose Head approves it', role: 'ph', path: EVENT },
      { id: '4.4', title: 'Safeguarding Lead reads the notes', role: 'safe', path: EVENT },
      { id: '4.5', title: 'It reaches the church calendar', role: 'rp', path: '/calendar' },
    ],
  },
  {
    title: '5. Over to the Resident Pastor (10 min)',
    steps: [
      { id: '5.1', title: 'Decide a church goal', role: 'rp', path: '/goals' },
      { id: '5.2', title: 'Decide time off and a project', role: 'rp', path: '/attention' },
    ],
  },
  {
    title: 'Only if asked',
    steps: [
      { id: 'A', title: 'The Greatness Brief', role: 'editor', path: '/newsletter' },
      { id: 'B', title: 'TECi journey', role: 'teci', path: '/teci' },
      { id: 'C', title: 'Members and second teams', role: 'coord', path: '/members' },
      { id: 'D', title: 'Leader resources', role: 'rp', path: '/resources' },
    ],
  },
];
