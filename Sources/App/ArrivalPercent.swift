//
//  ArrivalPercent.swift
//  ID3Maps host app. GENERATED (0-100, with Danish number words) – edit the generator, not the cases.
//
//  Siri phrases can only carry a parameter from a fixed list (AppEnum), not a free number, so the
//  arrival percent is an enum: "Hey Siri, ID3 ankomst 34" in one sentence (NoteMapsArrivalIntent).
//  Danish Siri may transcribe the number as a word ("fireogtredive"), hence the synonyms.
//

import AppIntents

enum ArrivalPercent: String, AppEnum {
    case p0
    case p1
    case p2
    case p3
    case p4
    case p5
    case p6
    case p7
    case p8
    case p9
    case p10
    case p11
    case p12
    case p13
    case p14
    case p15
    case p16
    case p17
    case p18
    case p19
    case p20
    case p21
    case p22
    case p23
    case p24
    case p25
    case p26
    case p27
    case p28
    case p29
    case p30
    case p31
    case p32
    case p33
    case p34
    case p35
    case p36
    case p37
    case p38
    case p39
    case p40
    case p41
    case p42
    case p43
    case p44
    case p45
    case p46
    case p47
    case p48
    case p49
    case p50
    case p51
    case p52
    case p53
    case p54
    case p55
    case p56
    case p57
    case p58
    case p59
    case p60
    case p61
    case p62
    case p63
    case p64
    case p65
    case p66
    case p67
    case p68
    case p69
    case p70
    case p71
    case p72
    case p73
    case p74
    case p75
    case p76
    case p77
    case p78
    case p79
    case p80
    case p81
    case p82
    case p83
    case p84
    case p85
    case p86
    case p87
    case p88
    case p89
    case p90
    case p91
    case p92
    case p93
    case p94
    case p95
    case p96
    case p97
    case p98
    case p99
    case p100

    var value: Int { Int(rawValue.dropFirst()) ?? 0 }

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Procent"
    static let caseDisplayRepresentations: [ArrivalPercent: DisplayRepresentation] = [
        .p0: DisplayRepresentation(title: "0", synonyms: ["0 procent", "0 %", "nul", "nul procent"]),
        .p1: DisplayRepresentation(title: "1", synonyms: ["1 procent", "1 %", "en", "et", "en procent"]),
        .p2: DisplayRepresentation(title: "2", synonyms: ["2 procent", "2 %", "to", "to procent"]),
        .p3: DisplayRepresentation(title: "3", synonyms: ["3 procent", "3 %", "tre", "tre procent"]),
        .p4: DisplayRepresentation(title: "4", synonyms: ["4 procent", "4 %", "fire", "fire procent"]),
        .p5: DisplayRepresentation(title: "5", synonyms: ["5 procent", "5 %", "fem", "fem procent"]),
        .p6: DisplayRepresentation(title: "6", synonyms: ["6 procent", "6 %", "seks", "seks procent"]),
        .p7: DisplayRepresentation(title: "7", synonyms: ["7 procent", "7 %", "syv", "syv procent"]),
        .p8: DisplayRepresentation(title: "8", synonyms: ["8 procent", "8 %", "otte", "otte procent"]),
        .p9: DisplayRepresentation(title: "9", synonyms: ["9 procent", "9 %", "ni", "ni procent"]),
        .p10: DisplayRepresentation(title: "10", synonyms: ["10 procent", "10 %", "ti", "ti procent"]),
        .p11: DisplayRepresentation(title: "11", synonyms: ["11 procent", "11 %", "elleve", "elleve procent"]),
        .p12: DisplayRepresentation(title: "12", synonyms: ["12 procent", "12 %", "tolv", "tolv procent"]),
        .p13: DisplayRepresentation(title: "13", synonyms: ["13 procent", "13 %", "tretten", "tretten procent"]),
        .p14: DisplayRepresentation(title: "14", synonyms: ["14 procent", "14 %", "fjorten", "fjorten procent"]),
        .p15: DisplayRepresentation(title: "15", synonyms: ["15 procent", "15 %", "femten", "femten procent"]),
        .p16: DisplayRepresentation(title: "16", synonyms: ["16 procent", "16 %", "seksten", "seksten procent"]),
        .p17: DisplayRepresentation(title: "17", synonyms: ["17 procent", "17 %", "sytten", "sytten procent"]),
        .p18: DisplayRepresentation(title: "18", synonyms: ["18 procent", "18 %", "atten", "atten procent"]),
        .p19: DisplayRepresentation(title: "19", synonyms: ["19 procent", "19 %", "nitten", "nitten procent"]),
        .p20: DisplayRepresentation(title: "20", synonyms: ["20 procent", "20 %", "tyve", "tyve procent"]),
        .p21: DisplayRepresentation(title: "21", synonyms: ["21 procent", "21 %", "enogtyve", "en og tyve", "enogtyve procent"]),
        .p22: DisplayRepresentation(title: "22", synonyms: ["22 procent", "22 %", "toogtyve", "to og tyve", "toogtyve procent"]),
        .p23: DisplayRepresentation(title: "23", synonyms: ["23 procent", "23 %", "treogtyve", "tre og tyve", "treogtyve procent"]),
        .p24: DisplayRepresentation(title: "24", synonyms: ["24 procent", "24 %", "fireogtyve", "fire og tyve", "fireogtyve procent"]),
        .p25: DisplayRepresentation(title: "25", synonyms: ["25 procent", "25 %", "femogtyve", "fem og tyve", "femogtyve procent"]),
        .p26: DisplayRepresentation(title: "26", synonyms: ["26 procent", "26 %", "seksogtyve", "seks og tyve", "seksogtyve procent"]),
        .p27: DisplayRepresentation(title: "27", synonyms: ["27 procent", "27 %", "syvogtyve", "syv og tyve", "syvogtyve procent"]),
        .p28: DisplayRepresentation(title: "28", synonyms: ["28 procent", "28 %", "otteogtyve", "otte og tyve", "otteogtyve procent"]),
        .p29: DisplayRepresentation(title: "29", synonyms: ["29 procent", "29 %", "niogtyve", "ni og tyve", "niogtyve procent"]),
        .p30: DisplayRepresentation(title: "30", synonyms: ["30 procent", "30 %", "tredive", "tredive procent"]),
        .p31: DisplayRepresentation(title: "31", synonyms: ["31 procent", "31 %", "enogtredive", "en og tredive", "enogtredive procent"]),
        .p32: DisplayRepresentation(title: "32", synonyms: ["32 procent", "32 %", "toogtredive", "to og tredive", "toogtredive procent"]),
        .p33: DisplayRepresentation(title: "33", synonyms: ["33 procent", "33 %", "treogtredive", "tre og tredive", "treogtredive procent"]),
        .p34: DisplayRepresentation(title: "34", synonyms: ["34 procent", "34 %", "fireogtredive", "fire og tredive", "fireogtredive procent"]),
        .p35: DisplayRepresentation(title: "35", synonyms: ["35 procent", "35 %", "femogtredive", "fem og tredive", "femogtredive procent"]),
        .p36: DisplayRepresentation(title: "36", synonyms: ["36 procent", "36 %", "seksogtredive", "seks og tredive", "seksogtredive procent"]),
        .p37: DisplayRepresentation(title: "37", synonyms: ["37 procent", "37 %", "syvogtredive", "syv og tredive", "syvogtredive procent"]),
        .p38: DisplayRepresentation(title: "38", synonyms: ["38 procent", "38 %", "otteogtredive", "otte og tredive", "otteogtredive procent"]),
        .p39: DisplayRepresentation(title: "39", synonyms: ["39 procent", "39 %", "niogtredive", "ni og tredive", "niogtredive procent"]),
        .p40: DisplayRepresentation(title: "40", synonyms: ["40 procent", "40 %", "fyrre", "fyrre procent"]),
        .p41: DisplayRepresentation(title: "41", synonyms: ["41 procent", "41 %", "enogfyrre", "en og fyrre", "enogfyrre procent"]),
        .p42: DisplayRepresentation(title: "42", synonyms: ["42 procent", "42 %", "toogfyrre", "to og fyrre", "toogfyrre procent"]),
        .p43: DisplayRepresentation(title: "43", synonyms: ["43 procent", "43 %", "treogfyrre", "tre og fyrre", "treogfyrre procent"]),
        .p44: DisplayRepresentation(title: "44", synonyms: ["44 procent", "44 %", "fireogfyrre", "fire og fyrre", "fireogfyrre procent"]),
        .p45: DisplayRepresentation(title: "45", synonyms: ["45 procent", "45 %", "femogfyrre", "fem og fyrre", "femogfyrre procent"]),
        .p46: DisplayRepresentation(title: "46", synonyms: ["46 procent", "46 %", "seksogfyrre", "seks og fyrre", "seksogfyrre procent"]),
        .p47: DisplayRepresentation(title: "47", synonyms: ["47 procent", "47 %", "syvogfyrre", "syv og fyrre", "syvogfyrre procent"]),
        .p48: DisplayRepresentation(title: "48", synonyms: ["48 procent", "48 %", "otteogfyrre", "otte og fyrre", "otteogfyrre procent"]),
        .p49: DisplayRepresentation(title: "49", synonyms: ["49 procent", "49 %", "niogfyrre", "ni og fyrre", "niogfyrre procent"]),
        .p50: DisplayRepresentation(title: "50", synonyms: ["50 procent", "50 %", "halvtreds", "halvtreds procent"]),
        .p51: DisplayRepresentation(title: "51", synonyms: ["51 procent", "51 %", "enoghalvtreds", "en og halvtreds", "enoghalvtreds procent"]),
        .p52: DisplayRepresentation(title: "52", synonyms: ["52 procent", "52 %", "tooghalvtreds", "to og halvtreds", "tooghalvtreds procent"]),
        .p53: DisplayRepresentation(title: "53", synonyms: ["53 procent", "53 %", "treoghalvtreds", "tre og halvtreds", "treoghalvtreds procent"]),
        .p54: DisplayRepresentation(title: "54", synonyms: ["54 procent", "54 %", "fireoghalvtreds", "fire og halvtreds", "fireoghalvtreds procent"]),
        .p55: DisplayRepresentation(title: "55", synonyms: ["55 procent", "55 %", "femoghalvtreds", "fem og halvtreds", "femoghalvtreds procent"]),
        .p56: DisplayRepresentation(title: "56", synonyms: ["56 procent", "56 %", "seksoghalvtreds", "seks og halvtreds", "seksoghalvtreds procent"]),
        .p57: DisplayRepresentation(title: "57", synonyms: ["57 procent", "57 %", "syvoghalvtreds", "syv og halvtreds", "syvoghalvtreds procent"]),
        .p58: DisplayRepresentation(title: "58", synonyms: ["58 procent", "58 %", "otteoghalvtreds", "otte og halvtreds", "otteoghalvtreds procent"]),
        .p59: DisplayRepresentation(title: "59", synonyms: ["59 procent", "59 %", "nioghalvtreds", "ni og halvtreds", "nioghalvtreds procent"]),
        .p60: DisplayRepresentation(title: "60", synonyms: ["60 procent", "60 %", "tres", "tres procent"]),
        .p61: DisplayRepresentation(title: "61", synonyms: ["61 procent", "61 %", "enogtres", "en og tres", "enogtres procent"]),
        .p62: DisplayRepresentation(title: "62", synonyms: ["62 procent", "62 %", "toogtres", "to og tres", "toogtres procent"]),
        .p63: DisplayRepresentation(title: "63", synonyms: ["63 procent", "63 %", "treogtres", "tre og tres", "treogtres procent"]),
        .p64: DisplayRepresentation(title: "64", synonyms: ["64 procent", "64 %", "fireogtres", "fire og tres", "fireogtres procent"]),
        .p65: DisplayRepresentation(title: "65", synonyms: ["65 procent", "65 %", "femogtres", "fem og tres", "femogtres procent"]),
        .p66: DisplayRepresentation(title: "66", synonyms: ["66 procent", "66 %", "seksogtres", "seks og tres", "seksogtres procent"]),
        .p67: DisplayRepresentation(title: "67", synonyms: ["67 procent", "67 %", "syvogtres", "syv og tres", "syvogtres procent"]),
        .p68: DisplayRepresentation(title: "68", synonyms: ["68 procent", "68 %", "otteogtres", "otte og tres", "otteogtres procent"]),
        .p69: DisplayRepresentation(title: "69", synonyms: ["69 procent", "69 %", "niogtres", "ni og tres", "niogtres procent"]),
        .p70: DisplayRepresentation(title: "70", synonyms: ["70 procent", "70 %", "halvfjerds", "halvfjerds procent"]),
        .p71: DisplayRepresentation(title: "71", synonyms: ["71 procent", "71 %", "enoghalvfjerds", "en og halvfjerds", "enoghalvfjerds procent"]),
        .p72: DisplayRepresentation(title: "72", synonyms: ["72 procent", "72 %", "tooghalvfjerds", "to og halvfjerds", "tooghalvfjerds procent"]),
        .p73: DisplayRepresentation(title: "73", synonyms: ["73 procent", "73 %", "treoghalvfjerds", "tre og halvfjerds", "treoghalvfjerds procent"]),
        .p74: DisplayRepresentation(title: "74", synonyms: ["74 procent", "74 %", "fireoghalvfjerds", "fire og halvfjerds", "fireoghalvfjerds procent"]),
        .p75: DisplayRepresentation(title: "75", synonyms: ["75 procent", "75 %", "femoghalvfjerds", "fem og halvfjerds", "femoghalvfjerds procent"]),
        .p76: DisplayRepresentation(title: "76", synonyms: ["76 procent", "76 %", "seksoghalvfjerds", "seks og halvfjerds", "seksoghalvfjerds procent"]),
        .p77: DisplayRepresentation(title: "77", synonyms: ["77 procent", "77 %", "syvoghalvfjerds", "syv og halvfjerds", "syvoghalvfjerds procent"]),
        .p78: DisplayRepresentation(title: "78", synonyms: ["78 procent", "78 %", "otteoghalvfjerds", "otte og halvfjerds", "otteoghalvfjerds procent"]),
        .p79: DisplayRepresentation(title: "79", synonyms: ["79 procent", "79 %", "nioghalvfjerds", "ni og halvfjerds", "nioghalvfjerds procent"]),
        .p80: DisplayRepresentation(title: "80", synonyms: ["80 procent", "80 %", "firs", "firs procent"]),
        .p81: DisplayRepresentation(title: "81", synonyms: ["81 procent", "81 %", "enogfirs", "en og firs", "enogfirs procent"]),
        .p82: DisplayRepresentation(title: "82", synonyms: ["82 procent", "82 %", "toogfirs", "to og firs", "toogfirs procent"]),
        .p83: DisplayRepresentation(title: "83", synonyms: ["83 procent", "83 %", "treogfirs", "tre og firs", "treogfirs procent"]),
        .p84: DisplayRepresentation(title: "84", synonyms: ["84 procent", "84 %", "fireogfirs", "fire og firs", "fireogfirs procent"]),
        .p85: DisplayRepresentation(title: "85", synonyms: ["85 procent", "85 %", "femogfirs", "fem og firs", "femogfirs procent"]),
        .p86: DisplayRepresentation(title: "86", synonyms: ["86 procent", "86 %", "seksogfirs", "seks og firs", "seksogfirs procent"]),
        .p87: DisplayRepresentation(title: "87", synonyms: ["87 procent", "87 %", "syvogfirs", "syv og firs", "syvogfirs procent"]),
        .p88: DisplayRepresentation(title: "88", synonyms: ["88 procent", "88 %", "otteogfirs", "otte og firs", "otteogfirs procent"]),
        .p89: DisplayRepresentation(title: "89", synonyms: ["89 procent", "89 %", "niogfirs", "ni og firs", "niogfirs procent"]),
        .p90: DisplayRepresentation(title: "90", synonyms: ["90 procent", "90 %", "halvfems", "halvfems procent"]),
        .p91: DisplayRepresentation(title: "91", synonyms: ["91 procent", "91 %", "enoghalvfems", "en og halvfems", "enoghalvfems procent"]),
        .p92: DisplayRepresentation(title: "92", synonyms: ["92 procent", "92 %", "tooghalvfems", "to og halvfems", "tooghalvfems procent"]),
        .p93: DisplayRepresentation(title: "93", synonyms: ["93 procent", "93 %", "treoghalvfems", "tre og halvfems", "treoghalvfems procent"]),
        .p94: DisplayRepresentation(title: "94", synonyms: ["94 procent", "94 %", "fireoghalvfems", "fire og halvfems", "fireoghalvfems procent"]),
        .p95: DisplayRepresentation(title: "95", synonyms: ["95 procent", "95 %", "femoghalvfems", "fem og halvfems", "femoghalvfems procent"]),
        .p96: DisplayRepresentation(title: "96", synonyms: ["96 procent", "96 %", "seksoghalvfems", "seks og halvfems", "seksoghalvfems procent"]),
        .p97: DisplayRepresentation(title: "97", synonyms: ["97 procent", "97 %", "syvoghalvfems", "syv og halvfems", "syvoghalvfems procent"]),
        .p98: DisplayRepresentation(title: "98", synonyms: ["98 procent", "98 %", "otteoghalvfems", "otte og halvfems", "otteoghalvfems procent"]),
        .p99: DisplayRepresentation(title: "99", synonyms: ["99 procent", "99 %", "nioghalvfems", "ni og halvfems", "nioghalvfems procent"]),
        .p100: DisplayRepresentation(title: "100", synonyms: ["100 procent", "100 %", "hundrede", "et hundrede", "hundred", "hundrede procent"]),
    ]
}
