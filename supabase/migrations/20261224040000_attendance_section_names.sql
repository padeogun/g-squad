-- =====================================================================================
-- Migration 84: attendance sections use the app's own team names (24 Dec 2026).
--
-- Paul: "Match the wordings to what exists in the app". The report kept the old Microsoft
-- Form's words for sections whose team has another name here. The three that differ take the
-- name of the team linked to them:
--   Junior Church   becomes  Junior Church - Seeds
--   Teenz Nation    becomes  412 Nation
--   Communications  becomes  Communications & Media
-- Assimilation already matches. Service Experience (filled by Ushers) and New Believers
-- (Maturity) keep their names: they say what is counted, not which team counts it.
--
-- Only the displayed name changes. Figures are stored by the section's fixed key, so nothing
-- moves. TEC Manchester only: other churches name their teams themselves.
-- =====================================================================================

update public.service_report_sections s
   set name = u.name, updated_at = now()
  from public.units u, public.churches c
 where c.slug = 'tec-manchester' and s.church_id = c.id
   and u.id = s.unit_id and u.church_id = s.church_id
   and (s.section::text, u.name) in (('junior_church', 'Junior Church - Seeds'),
                                     ('teenz_nation', '412 Nation'),
                                     ('communications', 'Communications & Media'));
