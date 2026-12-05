namespace glyphstorm;

// Original word bank, generated for Glyphstorm. Each pool is every word of one length packed
// back to back with no separators, so word i of length n is `pool[i * n..(i + 1) * n]`.
const WORDS2 = "asatbebydogoheifinisitmemynoofonorsotoupusweamanoxhiah";
const WORDS3 = "antarcashbatbaybeebogboxbudcabcapcatcowcubdamdendewdigdipdotdryeareelelfelkfanfigfinfogfoxgapgemgumhayhenhoghutinkjamjarjawjoykeykitlablaplidlogmapmudnapnetnutoakoarowlpanpawpeapenpiepigpitragramribrugsapskysuntaptintoyurnvanwebyakzipbedbuscupdayendeyeflygunhaticejetlegmixpotratseasitteatentoptubwarwaxwinzoo";
const WORDS4 = "ablearcharmyatomauntbakebarkbarnbeambeanbellbeltbirdboatboldboltbondbonebookbootbowlbulbcalmcampcardcavechipcityclayclipcoalcoatcodecoincoldcombcookcoolcordcorncrabcrowcubedartdawndeerdeskdialdishdivedockdomedoordovedrawdrumduskdustechoedgefacefairfarmfernfirefishflatfoldforkformfroggalegategiftglowgoatgoldgulfhallhandharphawkhealhelmherbhillhiveholdhookhornironjadejazzjumpkeenkitelamplanelarkleaflimelionlocklooplungmaskmastmeshmintmistmoonmossnestnoteovalpackpalmpathpeakpinepondpoolrainreefringroadrockroofrootroperustsailsaltsandsealseedshipsilksnowsoapsongstarstemtidetiletooltreevinewavewindwingwolfwoodyarnzone";
const WORDS5 = "acornalarmamberangleapplearrowbadgebakerbeachberrybladeblazebloomboardbravebreadbrickbridebrookbrushcabincamelcandycanoecargocedarchainchalkcharmchesschimecidercliffcloakcloudclovecoastcoralcranecrowndancedeltadreamdrifteagleemberfablefeastfiberfieldflameflintflockfluteforgefrostghostgiantgladeglassglobegraingrapegroveguardhavenhearthedgehoneyhorsehouseinletivoryjewelkayakknifelancelemonlightlilaclinenlunarmagicmaplemarshmedalmelonmoosemousenervenightnoblenorthnoveloceanoliveonionorbitotterpaintpanelpearlpetalpianopilotplankplantplazaplumepolarprismpulsequailquestquickquillravenridgeriverrobotrockyroyalruralsaberscalescoutshadesharkshellshineshoresirenskateslatesleepsmokesolarsparkspearspicespirespokespoonsquidstackstairstonestormstrawsugarsweetswiftswordtablethorntigertoasttorchtowertrailtrouttulipumbravaultvividwaterwhalewheatwheelwhiskwieldwovenyachtyoungzebra";
const WORDS6 = "anchorarcticautumnbasketbeaconbridgebronzebucketbuttercandlecanyoncarpetcastlecattlecherrycircleclovercobaltcoppercottoncradlecraterdesertdragonenginefalconfabricfingerflowerforestfossilfringegalaxygarlicgentlegingerglidergoldengravelharborhollowhunterislandjunglekettleladderlagoonlegendlizardmagnetmarblemeteormiddlemirrormittenmonkeymortarmuffinnaturenebulaneedlenimbleorchidoysterpaddlepalaceparrotpebblepencilpepperplanetpocketpotionprettypuzzlerabbitriddlerocketsaddlesafarishadowsignalsilversimplespiralspringsquarestatuestreamsummersunsetswitchsymboltempletunnelturtlevalleyvelvetvioletvoyagewalnutweaverwindowwinterwizardwonderyellowzephyr";
const WORDS7 = "absenceacrobatbalancebandagebanquetblanketbraverycabinetcaptaincaravanchamberchimneyclustercompasscottagecrystalcurrentdiamonddolphineclipseemeraldfortunegalleryglacierharvesthorizonjourneykingdomlanternmachinemonstermysterynaturalorchardpassagepelicanphoenixpioneerquantumrainbowsheltersilencethundertrumpetventurevillagewarriorwhisperwizardswondersyoghurt";
const WORDS8 = "absoluteairplanebackpackbluebirdcampfirecarnivalchampionchestnutdaylightdinosaurelephantengineerfiresidefirewallflagshipfrontiergardenerharmonichighlandhomewardkeyboardlandmarkmountainnotebookoutdoorspaintingplatformplaytimerailroadrooftopsshipyardskylightsnowfallsunshinetapestrytelegramtreasureuniversewildfirewoodlandworkshop";
const WORDS9 = "adventureafternoonblueprintbutterflychallengechocolatecommunitycrossroaddangerousdiscoveryfireplaceframeworkfurnituregrasslandhailstormhappinesshourglassinvisiblejellyfishlightninglunchtimemarketingmoonlightmotorcademountainsnightmareovergrownpineappleporcupinerainstormriversidescoundrelshipwrecksnowflakestarlightsunflowersurprisedtelescopethunderedtraditionwaterfallwindstorm";
const PHRASES0 = "iron gate,dark moon,red tide,salt wind,gold key,cold fire,night owl,wild oak,blue moth,sun gate,old bell,deep sea,fast fox,ash storm,sky tide,ink well";
const PHRASES1 = "silver fox,storm cloud,amber gate,hollow bell,glass moth,ember tide,frost wolf,coral reef,iron crown,night ferry,copper owl,winter gale";
const PHRASES2 = "midnight storm,thunder road,glass fortress,emerald comet,crimson tide,silent harbor,golden compass,burning meadow,hollow lantern,iron lighthouse";

fn word_pool(length: i32) -> const u8[:] {
    return match length {
        2 => WORDS2,
        3 => WORDS3,
        4 => WORDS4,
        5 => WORDS5,
        6 => WORDS6,
        7 => WORDS7,
        8 => WORDS8,
        9 => WORDS9,
        _ => "",
    };
}

fn word_count(length: i32) -> i32 { return word_pool(length).len as i32 / max(1, length); }

fn word_at(length: i32, index: i32) -> const u8[:] {
    let start = (index * length) as i64;
    return word_pool(length)[start..start + length];
}

fn phrase_pool(tier: i32) -> const u8[:] {
    return match tier { 0 => PHRASES0, 1 => PHRASES1, _ => PHRASES2 };
}

fn phrase_count(tier: i32) -> i32 {
    var count: i32 = 1;
    for byte in phrase_pool(tier) { if byte == ',' { count++; } }
    return count;
}

fn phrase_at(tier: i32, index: i32) -> const u8[:] {
    let pool = phrase_pool(tier);
    var seen:  i32 = 0;
    var start: i64 = 0;
    for byte, at in pool {
        if byte != ',' { continue; }
        if seen == index { return pool[start..at]; }
        seen++;
        start = at + 1;
    }
    return pool[start..];
}
