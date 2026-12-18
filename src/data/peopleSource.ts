// -------------------------------------------------------------------------------------
// Where member (people) rows are read from.
// Normally the people table, through row-level security. In a Super-Admin's "view as a
// leader" (migration 73) the database hides that table and offers support_people() instead:
// the same rows the leader sees, with contact and personal details left blank. Both accept the
// same column list and filters (.eq, .in, .is, .neq, .order), so callers don't change.
// -------------------------------------------------------------------------------------
import { supabase } from '../lib/supabase';
import { getSupportView } from '../lib/supportView';

export function selectPeople<Q extends string>(columns: Q) {
  // Typed from the column list exactly as supabase.from('people').select(...) is.
  const table = supabase.from('people').select(columns);
  if (!getSupportView()) return table;
  // Same shape for the callers; the function returns the same column names.
  return supabase.rpc('support_people').select(columns) as unknown as typeof table;
}
