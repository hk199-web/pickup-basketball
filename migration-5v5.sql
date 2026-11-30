-- ============================================================
-- Pickup – Migration: Spielmodus 5v5 zulassen
-- Stand 30.11.2026. Setzt migration-sicherheit-v1.1.sql voraus.
--
-- save_match erlaubt jetzt 2 bis 5 Spieler pro Team (vorher 2 bis 4).
-- Sonst unverändert gegenüber der Live-Fassung vom 30.11.2026.
-- Anzahl Teams bleibt 2 bis 4.
-- ============================================================

CREATE OR REPLACE FUNCTION public.save_match(p_game_mode integer, p_team_count integer, p_assign_mode text, p_season_id uuid, p_teams jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_n int := jsonb_array_length(p_teams);
  v_scores int[];
  v_max int;
  v_top int;
  v_match uuid;
  v_team uuid;
  v_ids jsonb;
  v_all int;
  v_distinct int;
BEGIN
  IF p_game_mode NOT BETWEEN 2 AND 5 THEN RAISE EXCEPTION 'Ungültiger Spielmodus'; END IF;
  IF v_n NOT BETWEEN 2 AND 4 OR v_n <> p_team_count THEN RAISE EXCEPTION 'Ungültige Anzahl Teams'; END IF;
  IF p_assign_mode NOT IN ('random','balanced','manual') THEN RAISE EXCEPTION 'Ungültiger Modus'; END IF;
  FOR i IN 0 .. v_n - 1 LOOP
    IF jsonb_array_length(coalesce(p_teams->i->'player_ids', '[]'::jsonb)) <> p_game_mode THEN
      RAISE EXCEPTION 'Team % braucht genau % Spieler', chr(65 + i), p_game_mode;
    END IF;
  END LOOP;
  SELECT count(*), count(DISTINCT pid) INTO v_all, v_distinct
    FROM jsonb_array_elements(p_teams) t, jsonb_array_elements_text(t->'player_ids') pid;
  IF v_all <> v_distinct THEN RAISE EXCEPTION 'Ein Spieler darf nur einmal pro Spiel vorkommen'; END IF;
  IF NOT public.is_admin()
     AND (SELECT count(*) FROM matches WHERE played_at > now() - interval '1 hour') >= 20 THEN
    RAISE EXCEPTION 'Zu viele Ergebnisse in kurzer Zeit – bitte später erneut versuchen';
  END IF;

  SELECT array_agg((t->>'score')::int ORDER BY o) INTO v_scores
    FROM jsonb_array_elements(p_teams) WITH ORDINALITY AS x(t, o);
  v_max := public.match_max_score(v_scores);
  SELECT count(*) INTO v_top FROM unnest(v_scores) s WHERE s = v_max;

  INSERT INTO matches (game_mode, team_count, assign_mode, season_id)
    VALUES (p_game_mode, p_team_count, p_assign_mode, p_season_id)
    RETURNING id INTO v_match;
  FOR i IN 0 .. v_n - 1 LOOP
    v_ids := p_teams->i->'player_ids';
    INSERT INTO match_teams (match_id, team_index, team_name, score, result)
      VALUES (v_match, i, 'Team ' || chr(65 + i), v_scores[i + 1],
              public.match_result(v_scores[i + 1], v_max, v_top))
      RETURNING id INTO v_team;
    INSERT INTO match_players (match_id, team_id, player_id)
      SELECT v_match, v_team, pid::uuid FROM jsonb_array_elements_text(v_ids) AS pid;
  END LOOP;
  RETURN v_match;
END $function$;
