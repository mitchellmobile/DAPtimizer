"""Broad genres for DAPtimizer. Hip-Hop, Rap and Boom Bap all go under Hip-Hop & Rap, so one choice finds them all.

It only sorts the names for choosing songs. The genres in the music files are never changed.
To add a genre, put its name on the right line below. Spaces, dashes and capital letters don't matter.
"""
import collections, re, unicodedata

# Broad genre: (names that mean all of it, kinds of it)
TABLE = {
    "Hip-Hop & Rap": ("hip hop", """abstract hip hop, alternative hip hop, beats, boom bap, bounce, cloud rap, conscious hip hop, crunk, dirty south, drill,
        east coast hip hop, g funk, gangsta, grime, horrorcore, hyphy, jazz rap, lofi beats, phonk, southern hip hop, trap, turntablism, west coast hip hop"""),
    "R&B & Soul": ("r&b soul, soul r&b", """r&b, soul, boogie, contemporary r&b, disco, doo wop, funk, go go, motown, neo soul, new jack swing, northern soul, p funk, quiet storm, urban"""),
    "Rock": ("rock", """acid rock, aor, alt rock, alternative, alternative rock, britpop, emo, garage rock, glam, grunge, hardcore, hardcore punk, indie, indie rock, jam band, krautrock,
        math rock, new wave, no wave, pop punk, post hardcore, post punk, post rock, power pop, prog, progressive, progressive rock, psychedelia, psychedelic, punk, rockabilly, rock and roll, rock opera,
        shoegaze, ska punk, slowcore, stoner, surf"""),
    "Metal": ("metal, heavy metal", "black metal, deathcore, death metal, djent, doom, grindcore, metalcore, nu metal, sludge, thrash"),
    "Pop": ("pop", "adult contemporary, ballad, bubblegum, c pop, cantopop, chanson, city pop, dance pop, dream pop, electropop, enka, eurovision, europop, hyperpop, indie pop, j pop, k pop, kayokyoku, mandopop, schlager, synthpop, teen pop, top 40"),
    "Electronic": ("electronic, electronica, electronic dance, dance electronic, dance, edm, electro", """ambient, bass, big beat, breakbeat, breakcore, breaks, chillout, chillwave, chiptune, club, darkwave, deep house, downbeat, downtempo,
        drone, drum and bass, dnb, dubstep, ebm, electroclash, eurobeat, eurodance, footwork, future bass, future funk, garage, glitch, glitch hop, hardstyle, house, idm, industrial, juke, jungle, leftfield, lofi, nu disco, psytrance, rave, synthwave,
        techno, trance, trip hop, uk garage, 2 step, vaporwave, wonky"""),
    "Jazz": ("jazz", """acid jazz, avant garde jazz, bebop, big band, bop, cool jazz, dixieland, free jazz, fusion, gypsy jazz, hard bop, jazz funk, jazz fusion, jazz rock, jazz soul, j fusion, latin jazz, post bop, ragtime,
        smooth jazz, soul jazz, spiritual jazz, swing"""),
    "Blues": ("blues", "boogie woogie, chicago blues, delta blues, electric blues, jump blues, zydeco"),
    "Country & Folk": ("country folk, folk country", "country, folk, alt country, americana, bluegrass, celtic, honky tonk, indie folk, outlaw, singer, songwriter, singer songwriter, traditional folk, western"),
    "Classical": ("classical", "baroque, chamber, choral, concerto, contemporary classical, early music, impressionist, medieval, minimalism, modern classical, neoclassical, opera, orchestra, orchestral, renaissance, romantic era, sonata, symphonic, symphony"),
    "Reggae": ("reggae", "dancehall, dub, lovers rock, ragga, reggae fusion, rocksteady, ska"),
    "Latin": ("latin", """bachata, bolero, bossa nova, corrido, cumbia, flamenco, latin pop, latin rock, latin urban, mariachi, merengue, mpb, mexicana, norteno, ranchera, reggaeton, regional mexicano, rock en espanol, salsa, samba, tango, tejano, urbano, vallenato"""),
    "World": ("world, world music, international, ethnic", "african, afrobeat, afrobeats, amapiano, arabic, balkan, bhangra, bollywood, calypso, desert blues, fado, gamelan, hawaiian, highlife, indian, klezmer, polka, qawwali, soca"),
    "Soundtracks": ("soundtrack, soundtracks, ost, original soundtrack", "anime, broadway, film, film score, game, games, movie, musical, musicals, score, scores, show tunes, stage and screen, theme, tv, video game, video game music"),
    "Easy Listening": ("easy listening", "exotica, healing, lounge, meditation, new age, relaxation, sleep, vocal, vocal pop"),
    "Gospel & Christian": ("gospel, christian, christian gospel, religious", "ccm, contemporary christian, hymns, praise and worship, spiritual, worship"),
    "Children's": ("children, childrens, childrens music, children's, kids", "lullaby, nursery rhymes"),
    "Holiday": ("holiday, christmas, xmas", "halloween"),
    "Spoken & Comedy": ("spoken word, spoken, comedy, speech", "audiobook, audiobooks, podcast, poetry, stand up"),
}
OTHER = "Other"
SAME = {"rnb": "rb", "rhythmblues": "rb", "rap": "hiphop", "raphiphop": "hiphop", "hiphoprap": "hiphop"}  # one genre with several names


def words(name):
    plain = "".join(c for c in unicodedata.normalize("NFKD", name.casefold()) if not unicodedata.combining(c))
    return [w for w in re.findall(r"[^\W_]+", re.sub(r"['\u2019]", "", plain)) if w not in ("and", "n", "the", "music")] or plain.split()


def key(name):
    """The same for every way to write one name: Hip-Hop, hip hop and HipHop."""
    k = "".join(words(name))
    return SAME.get(k, k)


WHOLE = {key(n): broad for broad, (whole, _) in TABLE.items() for n in whole.split(",")}
KNOWN = {**{key(n): broad for broad, (_, kinds) in TABLE.items() for n in kinds.split(",")}, **WHOLE}


def broad(name):
    """The broad genre a name belongs to. The end of a name says the most: Folk Rock is rock, and Jazz Rap is rap."""
    w = words(name)
    for end in range(len(w), 0, -1):
        for start in range(end):  # the longest first, so Trip Hop isn't taken for something else
            k = "".join(w[start:end])
            found = KNOWN.get(SAME.get(k, k))
            if found:
                return found
    return OTHER


def groups(songs):
    """The library's broad genres, each with its kinds: [{"name", "songs", "kinds": [{"name", "songs", "tags": [as written in the files]}]}].
    Songs marked with nothing narrower than the broad genre are the kind called General."""
    spelled, holds = collections.defaultdict(collections.Counter), collections.defaultdict(set)
    for i, s in enumerate(songs):
        for g in s["genres"]:
            k = key(g)
            at = (WHOLE[k], "") if k in WHOLE else (broad(g), k)
            spelled[at][g] += 1
            holds[at].add(i)
    out = []
    for name in sorted({b for b, _ in spelled}, key=lambda b: (b == OTHER, b.casefold())):
        kinds = [{"name": "General" if not k else min(c, key=lambda g: (-c[g], g)), "songs": len(holds[b, k]), "tags": sorted(c)}
                 for (b, k), c in spelled.items() if b == name]
        kinds.sort(key=lambda x: (x["name"] != "General", x["name"].casefold()))
        out.append({"name": name, "songs": len(set().union(*(holds[at] for at in spelled if at[0] == name))), "kinds": kinds})
    return out
