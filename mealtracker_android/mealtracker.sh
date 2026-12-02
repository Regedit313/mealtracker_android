
#!/data/data/com.termux/files/usr/bin/bash
set -u
set -o pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DATA_DIR="$HOME/storage/shared/mealtracker_data"
JSON="$DATA_DIR/mealtracker.json"

# Couleurs ANSI, limitées aux affichages.
GREEN=$'\033[32m'
RED=$'\033[31m'
YELLOW=$'\033[33m'
CYAN=$'\033[36m'
ORANGE=$'\033[38;5;208m'
RESET=$'\033[0m'

error_text() { printf '%s%s%s\n' "$ORANGE" "$1" "$RESET"; }

pause_error() {
    printf '\nAppuie sur Entrée pour revenir...'
    read -r _ || true
}

format_time() { date -d "@$1" '+%d/%m/%Y - %H:%M'; }

format_time_compact() {
    date -d "@$1" '+%d/%m/%Y à %Hh%M'
}

format_duration() {
    local s=$1 d h m
    (( s < 0 )) && s=0
    d=$((s / 86400))
    h=$(((s % 86400) / 3600))
    m=$(((s % 3600) / 60))
    if (( d > 0 )); then
        printf '%d j %d h %d min' "$d" "$h" "$m"
    elif (( h > 0 )); then
        printf '%d h %d min' "$h" "$m"
    else
        printf '%d min' "$m"
    fi
}

parse_day() {
    local input="$1" digits dd mm yyyy iso
    if [[ "$input" =~ ^[0-9]{8}$ ]]; then
        digits="$input"
    elif [[ "$input" =~ ^[0-9]{2}/[0-9]{2}/[0-9]{4}$ ]]; then
        digits="${input//\//}"
    elif [[ "$input" =~ ^[0-9]{2}[[:space:]]+[0-9]{2}[[:space:]]+[0-9]{4}$ ]]; then
        digits="${input//[[:space:]]/}"
    else
        return 1
    fi
    dd="${digits:0:2}"
    mm="${digits:2:2}"
    yyyy="${digits:4:4}"
    iso="$yyyy-$mm-$dd"
    [[ "$(date -d "$iso" +%F 2>/dev/null)" == "$iso" ]] || return 1
    printf '%s' "$iso"
}

parse_hour() {
    local input="$1" digits hh mm
    if [[ "$input" =~ ^[0-9]{4}$ ]]; then
        digits="$input"
    elif [[ "$input" =~ ^[0-9]{2}:[0-9]{2}$ ]]; then
        digits="${input//:/}"
    elif [[ "$input" =~ ^[0-9]{2}[hH][0-9]{2}$ ]]; then
        digits="${input//[hH]/}"
    elif [[ "$input" =~ ^[0-9]{2}[[:space:]]+[0-9]{2}$ ]]; then
        digits="${input//[[:space:]]/}"
    else
        return 1
    fi
    hh="${digits:0:2}"
    mm="${digits:2:2}"
    (( 10#$hh <= 23 && 10#$mm <= 59 )) || return 1
    printf '%s:%s' "$hh" "$mm"
}

valid_json() {
    jq -e '
        .version == 3 and
        (.interval_hours |
            type == "number" and . == floor and . >= 1 and . <= 720) and
        (.boost_effect_hours |
            type == "number" and . == floor and . >= 1 and . <= 720) and
        (.boost_display_hours |
            type == "number" and . == floor and . >= 1 and . <= 720) and
        (.meals | type == "array") and
        (.boosts | type == "array") and
        (.nutris | type == "array") and
        (all(.meals[];
            (.timestamp | type == "number" and . == floor) and
            (.with_boost | type == "boolean") and
            (.with_nutri | type == "boolean")
        )) and
        (all(.boosts[];
            (.timestamp | type == "number" and . == floor) and
            (.with_meal | type == "boolean")
        )) and
        (all(.nutris[];
            (.timestamp | type == "number" and . == floor) and
            (.with_meal == true)
        )) and
        ([.meals[].timestamp] ==
            ([.meals[].timestamp] | sort | unique)) and
        ([.boosts[].timestamp] ==
            ([.boosts[].timestamp] | sort | unique)) and
        ([.nutris[].timestamp] ==
            ([.nutris[].timestamp] | sort | unique))
    ' "$1" >/dev/null 2>&1
}

init_data() {
    local tmp
    mkdir -p "$DATA_DIR" || return 1
    if [[ ! -e "$JSON" ]]; then
        tmp=$(mktemp "$DATA_DIR/.initial.XXXXXXXX") || return 1
        if ! printf '{"version":3,"interval_hours":12,"boost_effect_hours":6,"boost_display_hours":12,"meals":[],"boosts":[],"nutris":[]}\n' > "$tmp"; then
            rm -f "$tmp"
            return 1
        fi
        if [[ -e "$JSON" ]]; then
            rm -f "$tmp"
        else
            mv -n "$tmp" "$JSON" || {
                rm -f "$tmp"
                return 1
            }
            rm -f "$tmp"
        fi
    fi
    if ! valid_json "$JSON"; then
        error_text "ERREUR : JSON absent, invalide ou d'une ancienne version : $JSON"
        echo "Aucune donnée écrasée. Sauvegarde éventuelle : $JSON.bak"
        return 1
    fi
}

commit_json() {
    local tmp backup
    tmp=$(mktemp "$DATA_DIR/.new.XXXXXXXX") || return 1
    if ! jq "$@" "$JSON" > "$tmp" ||
       ! valid_json "$tmp"; then
        rm -f "$tmp"
        error_text 'ERREUR : enregistrement non effectué. JSON inchangé.'
        return 1
    fi
    backup=$(mktemp "$DATA_DIR/.bak.XXXXXXXX") || {
        rm -f "$tmp"
        return 1
    }
    if ! cp "$JSON" "$backup" ||
       ! mv -f "$backup" "$JSON.bak"; then
        rm -f "$tmp" "$backup"
        error_text 'ERREUR : sauvegarde impossible. JSON inchangé.'
        return 1
    fi
    if ! mv -f "$tmp" "$JSON"; then
        rm -f "$tmp"
        error_text 'ERREUR : écriture JSON impossible.'
        return 1
    fi
}

latest_meal() {
    jq -r '
        if (.meals | length) == 0
        then empty
        else .meals[-1].timestamp
        end
    ' "$JSON"
}

latest_boost() {
    jq -r '
        if (.boosts | length) == 0
        then empty
        else .boosts[-1].timestamp
        end
    ' "$JSON"
}

latest_nutri() {
    jq -r '
        if (.nutris | length) == 0
        then empty
        else .nutris[-1].timestamp
        end
    ' "$JSON"
}

previous_boost() {
    jq -r --argjson t "$1" '
        [.boosts[] | select(.timestamp < $t) | .timestamp] |
        if length == 0 then empty else max end
    ' "$JSON"
}

preview_boost() {
    local timestamp="$1" estimated="${2:-false}" previous effect end remaining choice
    if [[ "$estimated" == true ]]; then
        timestamp=$(date +%s)
    fi
    effect=$(jq -r '.boost_effect_hours' "$JSON")
    end=$((timestamp + effect * 3600))
    previous=$(previous_boost "$timestamp")
    clear 2>/dev/null || true
    echo 'Simulation BOOST'
    echo '-------------------'
    echo
    if [[ "$estimated" == true ]]; then
        echo 'Horaires estimés.'
        echo 'Heure définitive à la confirmation.'
        echo
    fi
    printf 'BOOST : %s\n' "$(format_time "$timestamp")"
    printf 'Fin effet BOOST estimée : \033[33m%s\033[0m\n' "$(format_time "$end")"
    printf 'Durée estimée : %s h\n' "$effect"
    if [[ -n "$previous" ]]; then
        remaining=$((previous + effect * 3600 - timestamp))
        if (( remaining > 0 )); then
            echo
            printf '%s' "$RED"
            echo 'ATTENTION : intervalle configuré non écoulé.'
            printf 'BOOST précédent : %s\n' "$(format_time "$previous")"
            printf 'Temps depuis précédent : %s\n' \
                "$(format_duration "$((timestamp - previous))")"
            printf 'Écart restant : %s\n' \
                "$(format_duration "$remaining")"
            printf '%s' "$RESET"
        fi
    fi
    echo
    echo '1) Confirmer'
    echo '0) Annuler'
    echo
    read -r -p 'Choix : ' choice || return 1
    [[ "$choice" == 1 ]]
}

check_meal_time() {
    local ts="$1" last now
    now=$(date +%s)
    last=$(latest_meal)
    if (( ts > now )); then
        error_text 'Impossible : REPAS dans le futur.'
        return 1
    fi
    if [[ -n "$last" ]] && (( ts <= last )); then
        error_text 'Impossible : le REPAS doit être après le dernier REPAS.'
        return 1
    fi
}

choose_nutri() {
    local choice
    clear 2>/dev/null || true
    echo 'NUTRI'
    echo
    echo '1) Avec NUTRI'
    echo '2) Sans NUTRI'
    echo '0) Annuler'
    echo
    read -r -p 'Choix : ' choice || return 1
    case "$choice" in
        1)
            WITH_NUTRI=true
            ;;
        2)
            WITH_NUTRI=false
            ;;
        0|"")
            return 1
            ;;
        *)
            error_text 'Choix invalide. Rien enregistré.'
            pause_error
            return 1
            ;;
    esac
}

write_meal() {
    local ts="$1" with_boost="$2" with_nutri="$3"
    if [[ "$with_boost" == true ]]; then
        if jq -e --argjson t "$ts" '
            any(.boosts[]; .timestamp == $t)
        ' "$JSON" >/dev/null; then
            error_text 'Un BOOST existe déjà à cette heure. REPAS non enregistré.'
            return 1
        fi
    fi
    if [[ "$with_nutri" == true ]]; then
        if jq -e --argjson t "$ts" '
            any(.nutris[]; .timestamp == $t)
        ' "$JSON" >/dev/null; then
            error_text 'Un NUTRI existe déjà à cette heure. REPAS non enregistré.'
            return 1
        fi
    fi
    commit_json \
        --argjson t "$ts" \
        --argjson b "$with_boost" \
        --argjson n "$with_nutri" '
        .meals += [
            {
                "timestamp": $t,
                "with_boost": $b,
                "with_nutri": $n
            }
        ] |
        (if $b then
            .boosts += [
                {"timestamp":$t,"with_meal":true}
            ]
        else
            .
        end) |
        (if $n then
            .nutris += [
                {"timestamp":$t,"with_meal":true}
            ]
        else
            .
        end) |
        .boosts |= sort_by(.timestamp) |
        .nutris |= sort_by(.timestamp)
    '
}

meal_with_choice() {
    local ts="${1:-}" choice with_boost instant=false
    if [[ -z "$ts" ]]; then
        instant=true
    else
        check_meal_time "$ts" || {
            pause_error
            return
        }
    fi
    choose_nutri || return
    clear 2>/dev/null || true
    if [[ "$instant" == true ]]; then
        echo 'REPAS : heure à la validation'
    else
        printf 'REPAS : \033[32m%s\033[0m\n' "$(format_time "$ts")"
    fi
    echo
    echo '1) Avec BOOST'
    echo '2) Sans BOOST'
    echo '0) Annuler'
    echo
    read -r -p 'Choix : ' choice || return
    case "$choice" in
        1)
            if ! preview_boost "$ts" "$instant"; then
                return
            fi
            with_boost=true
            ;;
        2)
            with_boost=false
            ;;
        0|"")
            return
            ;;
        *)
            error_text 'Choix invalide. Rien enregistré.'
            pause_error
            return
            ;;
    esac
    if [[ "$instant" == true ]]; then
        ts=$(date +%s)
    fi
    check_meal_time "$ts" || {
        pause_error
        return
    }
    write_meal "$ts" "$with_boost" "$WITH_NUTRI" || pause_error
}

read_manual_timestamp() {
    local input day hour ts
    echo "Date (JJ MM AAAA, Entrée = aujourd'hui)" >&2
    read -r -p 'Date : ' input || return 1
    if [[ -z "$input" ]]; then
        day=$(date +%F)
    else
        day=$(parse_day "$input") || return 1
    fi
    echo 'Heure obligatoire (HH MM)' >&2
    read -r -p 'Heure : ' input || return 1
    hour=$(parse_hour "$input") || return 1
    ts=$(date -d "$day $hour:00" +%s 2>/dev/null) || return 1
    [[ "$(date -d "@$ts" '+%F %H:%M')" == "$day $hour" ]] ||
        return 1
    (( ts <= $(date +%s) )) || return 1
    printf '%s' "$ts"
}

manual_meal() {
    local ts
    clear 2>/dev/null || true
    echo 'Ajouter un REPAS en retard'
    echo
    ts=$(read_manual_timestamp) || {
        error_text 'Date/heure invalide ou future. Rien enregistré.'
        pause_error
        return
    }
    meal_with_choice "$ts"
}

boost_at() {
    local ts="$1"
    if jq -e --argjson t "$ts" '
        any(.boosts[]; .timestamp == $t)
    ' "$JSON" >/dev/null; then
        error_text 'Un BOOST existe déjà à cet horaire.'
        pause_error
        return
    fi
    if preview_boost "$ts"; then
        commit_json --argjson t "$ts" '
            .boosts += [
                {"timestamp":$t,"with_meal":false}
            ] |
            .boosts |= sort_by(.timestamp)
        ' || pause_error
    fi
}

manual_boost() {
    local ts
    clear 2>/dev/null || true
    echo 'Ajouter un BOOST en retard'
    echo
    ts=$(read_manual_timestamp) || {
        error_text 'Date/heure invalide ou future. Rien enregistré.'
        pause_error
        return
    }
    boost_at "$ts"
}

manual_menu() {
    local choice
    while true; do
        clear 2>/dev/null || true
        echo 'Ajout manuel'
        echo
        echo '1) REPAS en retard'
        echo '3) BOOST en retard'
        echo '0) Retour'
        echo
        read -r -p 'Choix : ' choice || return
        case "$choice" in
            1)
                manual_meal
                return
                ;;
            3)
                manual_boost
                return
                ;;
            0|"")
                return
                ;;
            *)
                error_text 'Choix invalide.'
                pause_error
                ;;
        esac
    done
}

show_menu() {
    local now last boost nutri interval effect display next diff end elapsed meal_color
    clear 2>/dev/null || true
    now=$(date +%s)
    last=$(latest_meal)
    boost=$(latest_boost)
    nutri=$(latest_nutri)
    interval=$(jq -r '.interval_hours' "$JSON")
    effect=$(jq -r '.boost_effect_hours' "$JSON")
    display=$(jq -r '.boost_display_hours' "$JSON")
    echo 'mealtracker_android'
    echo '-------------------'
    if [[ -z "$last" ]]; then
        echo 'Dernier REPAS : Aucun'
        echo 'Prochain REPAS : --'
    else
        printf 'Dernier REPAS : %s\n' \
            "$(format_time_compact "$last")"
        next=$((last + interval * 3600))
        diff=$((next - now))
        if (( diff >= 0 )); then meal_color="$GREEN"; else meal_color="$RED"; fi
        printf '%s(il y a %s)%s\n' "$meal_color" \
            "$(format_duration "$((now - last))")" "$RESET"
        if (( diff >= 0 )); then
            printf 'Prochain REPAS : %s à %s%s%s\n' \
                "$(date -d "@$next" '+%d/%m/%Y')" "$GREEN" \
                "$(date -d "@$next" '+%Hh%M')" "$RESET"
            printf '\033[32m(dans %s)\033[0m\n' \
                "$(format_duration "$diff")"
        else
            printf 'Prochain REPAS : %s\n' \
                "$(format_time_compact "$next")"
            printf '\033[31m(dépassé de %s)\033[0m\n' \
                "$(format_duration "$((-diff))")"
        fi
    fi
    printf 'Intervalle REPAS : %s h\n' "$interval"
    if [[ -n "$boost" ]]; then
        elapsed=$((now - boost))
        if (( elapsed >= 0 && elapsed < display * 3600 )); then
            echo
            printf 'Dernier BOOST : %s\n' \
                "$(format_time_compact "$boost")"
            printf '\033[33m(il y a %s)\033[0m\n' \
                "$(format_duration "$elapsed")"
            end=$((boost + effect * 3600))
            if (( now < end )); then
                printf 'Fin effet BOOST : %s\n' \
                    "$(format_time_compact "$end")"
                printf '\033[33m(dans %s)\033[0m\n' \
                    "$(format_duration "$((end - now))")"
            else
                printf 'Fin effet BOOST : %s\n' \
                    "$(format_time_compact "$end")"
                printf '%s(effet terminé)%s\n' "$YELLOW" "$RESET"
            fi
        fi
    fi
    echo
    if [[ -z "$nutri" ]]; then
        echo 'Dernier NUTRI : Aucun'
    else
        printf 'Dernier NUTRI : %s\n' \
            "$(format_time_compact "$nutri")"
        printf '\033[36m(il y a %s)\033[0m\n' \
            "$(format_duration "$((now - nutri))")"
    fi
    echo
    echo '1) Enregistrer un REPAS'
    echo '3) Enregistrer un BOOST'
    echo '5) Ajout manuel'
    echo '7) Historique'
    echo '8) Actualiser'
    echo '9) Setup / Update'
    echo '0) Quitter'
    echo
}

history_view() {
    local start="$1" end="$2" label="$3"
    local from to nextday raw view
    local ts priority kind assoc
    local meals=0 boosts=0 nutris=0 page total last answer
    from=$(date -d "$start 00:00:00" +%s) || return 1
    nextday=$(date -d "$end +1 day" +%F) || return 1
    to=$(date -d "$nextday 00:00:00" +%s) || return 1
    raw=$(mktemp) || return 1
    view=$(mktemp) || {
        rm -f "$raw"
        return 1
    }
    if ! jq -r --argjson a "$from" --argjson b "$to" '
        (
            .meals[] |
            select(.timestamp >= $a and .timestamp < $b) |
            [.timestamp,1,"MEAL",.with_boost] | @tsv
        ),
        (
            .boosts[] |
            select(.timestamp >= $a and .timestamp < $b) |
            [.timestamp,2,"BOOST",.with_meal] | @tsv
        ),
        (
            .nutris[] |
            select(.timestamp >= $a and .timestamp < $b) |
            [.timestamp,3,"NUTRI",.with_meal] | @tsv
        )
    ' "$JSON" |
    sort -s -t $'\t' -k1,1n -k2,2n > "$raw"; then
        rm -f "$raw" "$view"
        error_text 'Erreur de lecture historique.'
        pause_error
        return 1
    fi
    {
        echo "Historique : $label"
        echo "Du $(date -d "$start" +%d/%m/%Y) au $(date -d "$end" +%d/%m/%Y)"
        echo '--------------------------------'
    } > "$view"
    while IFS=$'\t' read -r ts priority kind assoc; do
        [[ -z "$ts" ]] && continue
        case "$kind" in
            MEAL)
                printf '\033[32m%s : REPAS\033[0m\n' \
                    "$(format_time "$ts")" >> "$view"
                ((meals += 1))
                ;;
            BOOST)
                if [[ "$assoc" == true ]]; then
                    printf '\033[33m%s : BOOST (avec REPAS)\033[0m\n' \
                        "$(format_time "$ts")" >> "$view"
                else
                    printf '\033[33m%s : BOOST\033[0m\n' \
                        "$(format_time "$ts")" >> "$view"
                fi
                ((boosts += 1))
                ;;
            NUTRI)
                printf '\033[36m%s : NUTRI (avec REPAS)\033[0m\n' \
                    "$(format_time "$ts")" >> "$view"
                ((nutris += 1))
                ;;
        esac
    done < "$raw"
    {
        echo '--------------------------------'
        echo "REPAS : $meals | BOOST : $boosts | NUTRI : $nutris"
    } >> "$view"
    rm -f "$raw"
    total=$(wc -l < "$view")
    page=1
    while (( page <= total )); do
        clear 2>/dev/null || true
        last=$((page + 22))
        (( last > total )) && last=$total
        sed -n "${page},${last}p" "$view"
        if (( last == total )); then
            pause_error
            break
        fi
        echo
        read -r -p 'Entrée : suite | q : retour : ' answer || break
        [[ "$answer" == q || "$answer" == Q ]] && break
        page=$((last + 1))
    done
    rm -f "$view"
}

history_menu() {
    local choice today first start end input
    while true; do
        clear 2>/dev/null || true
        echo 'Historique des REPAS, BOOST et NUTRI'
        echo
        echo '1) 7 derniers jours'
        echo '2) 30 derniers jours'
        echo "3) Tout l'historique"
        echo '4) Choisir une période'
        echo '0) Retour'
        echo
        read -r -p 'Choix : ' choice || return
        today=$(date +%F)
        first=$(jq -r '
            (
                [.meals[].timestamp] +
                [.boosts[].timestamp] +
                [.nutris[].timestamp]
            ) |
            if length == 0 then empty else min end
        ' "$JSON")
        [[ -n "$first" ]] && first=$(date -d "@$first" +%F)
        case "$choice" in
            1)
                start=$(date -d "$today -6 days" +%F)
                history_view "$start" "$today" '7 jours'
                ;;
            2)
                start=$(date -d "$today -29 days" +%F)
                history_view "$start" "$today" '30 jours'
                ;;
            3)
                if [[ -n "$first" ]]; then
                    history_view "$first" "$today" 'complet'
                else
                    echo 'Historique vide.'
                    pause_error
                fi
                ;;
            4)
                echo 'Date : JJ MM AAAA (Entrée = limite automatique)'
                read -r -p 'À partir du : ' input || return
                if [[ -z "$input" ]]; then
                    start="$first"
                else
                    start=$(parse_day "$input") || {
                        error_text 'Date de début invalide.'
                        pause_error
                        continue
                    }
                fi
                read -r -p "Jusqu'au    : " input || return
                if [[ -z "$input" ]]; then
                    end="$today"
                else
                    end=$(parse_day "$input") || {
                        error_text 'Date de fin invalide.'
                        pause_error
                        continue
                    }
                fi
                if [[ -z "$start" ]]; then
                    echo 'Historique vide.'
                    pause_error
                    continue
                fi
                if [[ "$end" < "$start" ]]; then
                    error_text 'La fin doit être après le debut.'
                    pause_error
                    continue
                fi
                history_view "$start" "$end" 'période choisie'
                ;;
            0|"")
                return
                ;;
            *)
                error_text 'Choix invalide.'
                pause_error
                ;;
        esac
    done
}

change_hours() {
    local field="$1" title="$2" choice hours
    while true; do
        clear 2>/dev/null || true
        printf '%s : %s h\n' "$title" \
            "$(jq -r --arg f "$field" '.[$f]' "$JSON")"
        echo
        echo '1) 6 heures'
        echo '2) 8 heures'
        echo '3) 10 heures'
        echo '4) 12 heures'
        echo '5) Autre durée en heures'
        echo '0) Retour'
        echo
        read -r -p 'Choix : ' choice || return
        case "$choice" in
            1) hours=6 ;;
            2) hours=8 ;;
            3) hours=10 ;;
            4) hours=12 ;;
            5)
                read -r -p 'Heures (1 à 720) : ' hours || return
                if [[ ! "$hours" =~ ^[0-9]{1,3}$ ]] ||
                   (( 10#$hours < 1 || 10#$hours > 720 )); then
                    error_text 'Durée invalide.'
                    pause_error
                    continue
                fi
                hours=$((10#$hours))
                ;;
            0|"")
                return
                ;;
            *)
                error_text 'Choix invalide.'
                pause_error
                continue
                ;;
        esac
        if commit_json --arg f "$field" --argjson h "$hours" \
            '.[$f] = $h'; then
            return
        else
            pause_error
        fi
    done
}

setup_menu() {
    local choice
    while true; do
        clear 2>/dev/null || true
        echo 'Setup / Update'
        echo
        printf '1) Intervalle REPAS : %s h\n' \
            "$(jq -r '.interval_hours' "$JSON")"
        printf '3) Effet BOOST estimé : %s h\n' \
            "$(jq -r '.boost_effect_hours' "$JSON")"
        printf '5) Affichage BOOST : %s h\n' \
            "$(jq -r '.boost_display_hours' "$JSON")"
        echo '9) Run Setup / Update'
        echo '0) Retour'
        echo
        read -r -p 'Choix : ' choice || return
        case "$choice" in
            1)
                change_hours interval_hours 'Intervalle REPAS'
                ;;
            3)
                change_hours boost_effect_hours 'Effet BOOST estimé'
                ;;
            5)
                change_hours boost_display_hours 'Affichage BOOST'
                ;;
            9)
                bash "$APP_DIR/mealtracker_setup.sh"
                ;;
            0|"")
                return
                ;;
            *)
                error_text 'Choix invalide.'
                pause_error
                ;;
        esac
    done
}

show_unconfigured_menu() {
    clear 2>/dev/null || true
    echo 'mealtracker_android'
    echo '-------------------'
    error_text 'Configuration indisponible.'
    echo 'Utilise 9) Setup / Update.'
    echo
    echo '1) Enregistrer un REPAS'
    echo '3) Enregistrer un BOOST'
    echo '5) Ajout manuel'
    echo '7) Historique'
    echo '8) Actualiser'
    echo '9) Setup / Update'
    echo '0) Quitter'
    echo
}

main() {
    local choice ready
    while true; do
        ready=true
        if ! command -v jq >/dev/null 2>&1; then
            ready=false
        elif ! init_data; then
            ready=false
        fi
        if [[ "$ready" == true ]]; then
            show_menu
        else
            show_unconfigured_menu
        fi
        read -r -p 'Choix : ' choice || break
        if [[ "$ready" == false ]]; then
            case "$choice" in
                9) bash "$APP_DIR/mealtracker_setup.sh" ;;
                8) : ;;
                0|"") break ;;
                *) error_text 'Configuration requise. Lance 9) Setup / Update.'; pause_error ;;
            esac
            continue
        fi
        case "$choice" in
            1)
                meal_with_choice
                ;;
            3)
                boost_at "$(date +%s)"
                ;;
            5)
                manual_menu
                ;;
            7)
                history_menu
                ;;
            8)
                :
                ;;
            9)
                setup_menu
                ;;
            0|"")
                break
                ;;
            *)
                error_text 'Choix invalide.'
                pause_error
                ;;
        esac
    done
}

main "$@"
