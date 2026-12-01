
#!/data/data/com.termux/files/usr/bin/bash
# Setup non destructif pour REPAS, BOOST et NUTRI (version 3).
set -u

DATA_DIR="$HOME/storage/shared/mealtracker_data"
JSON="$DATA_DIR/mealtracker.json"

finish() {
    local status="$1"
    echo
    read -r -p 'Press Enter to continue...' _ || true
    exit "$status"
}

echo 'MealTracker BOOST - Setup / Update'

if [ ! -d ~/storage/shared ]; then
    echo
    echo "Setting up storage..."
    echo "If Android asks for permission, please allow it."
    echo

    if command -v termux-setup-storage >/dev/null 2>&1; then
        termux-setup-storage
    else
        echo
        printf '\033[38;5;208m%s\033[0m\n' "Warning: termux-setup-storage command was not found."
        echo "Storage access may not be configured correctly."
    fi
else
    echo
    echo "Storage is already configured."
fi

if ! command -v jq >/dev/null 2>&1; then
    echo 'Installation de jq...'

    pkg install -y jq || {
        printf '\033[38;5;208m%s\033[0m\n' 'Échec installation jq.'
        finish 1
    }
else
    echo 'jq déjà installé : OK'
fi

mkdir -p "$DATA_DIR" || {
    printf '\033[38;5;208m%s\033[0m\n' 'Erreur dossier de données.'
    finish 1
}

if [[ ! -e "$JSON" ]]; then
    tmp=$(mktemp "$DATA_DIR/.initial.XXXXXXXX") || finish 1

    if ! printf '{"version":3,"interval_hours":12,"boost_effect_hours":6,"boost_display_hours":12,"meals":[],"boosts":[],"nutris":[]}\n' > "$tmp" ||
       ! mv -n "$tmp" "$JSON"; then

        rm -f "$tmp"
        printf '\033[38;5;208m%s\033[0m\n' 'Échec création JSON.'
        finish 1
    fi

    rm -f "$tmp"

    echo 'Nouvel historique REPAS, BOOST et NUTRI initialisé.'
    echo 'REPAS : 12 h | Effet BOOST : 6 h | Affichage BOOST : 12 h'

else

    if ! jq -e '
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
    ' "$JSON" >/dev/null 2>&1; then

        printf '\033[38;5;208m%s\033[0m\n' 'JSON existant incompatible avec la version 3.'
        echo 'Aucune modification effectuée.'
        echo "Pour repartir de zéro, sauvegarde ou supprime toi-même l'ancien JSON."
        finish 1
    fi

    echo 'Historique REPAS, BOOST, NUTRI et réglages existants conservés.'
fi

echo "Données : $JSON"
echo 'Setup terminé.'

finish 0

