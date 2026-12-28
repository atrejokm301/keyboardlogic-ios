import Foundation

/// Beta 53: words often written wrong, and what they are. Not slips of the finger ("definately", "wierd", "nesecito"): the
/// letters the user meant to type, so where they landed says nothing, and a commoner neighbour would win ("wierd" →
/// "wired"). Written for this keyboard. Every line: the right word, then the ways it's written wrong. Dropped accents and
/// slang aren't mistakes and aren't here.
enum CommonMisspellings {
    /// Written wrong (lowercased) → right.
    static let fixes:[String: String] = {
        var fixes:[String: String] = [:]
        for line in (english + "\n" + spanish).split(separator: "\n") {
            let parts = line.split(separator: ":")
            guard parts.count == 2 else { continue }
            for wrong in parts[1].split(separator: " ") { fixes[String(wrong)] = String(parts[0]) }
        }
        return fixes
    }()

    private static let english = """
    a lot:alot
    absence:absense abscence
    accept:exept
    acceptable:acceptible
    accidentally:accidently accidentaly
    accommodate:accomodate acommodate
    accommodation:accomodation
    achieve:acheive achive
    acknowledge:acknowlege
    acquire:aquire
    acquaintance:aquaintance acquaintence
    across:accross
    address:adress addres
    advertisement:advertisment
    aggressive:agressive
    allegiance:allegience
    already:allready
    always:allways alwasy
    amateur:amatuer amature
    apparently:apparantly aparently
    apparent:apparant
    appearance:apperance appearence
    appreciate:apreciate appriciate
    argument:arguement
    assassination:assasination
    at least:atleast
    attendance:attendence
    available:availible avaliable avalable
    bargain:bargin
    basically:basicly basicaly
    beautiful:beatiful beautifull beutiful
    because:becuase becasue becaus beacuse becouse
    before:befor
    beginning:begining
    behavior:behavoir
    believe:beleive belive
    belief:beleif
    benefit:benifit
    birthday:birtday brithday
    broccoli:brocolli
    business:buisness bussiness busness
    calendar:calender
    category:catagory
    ceiling:cieling
    cemetery:cemetary
    certain:certian
    chief:cheif
    colleague:collegue
    coming:comming
    commitment:committment
    committee:comittee commitee
    completely:completly completley
    conscience:concience
    conscious:concious
    consensus:concensus
    controversy:contraversy
    convenient:convinient
    correspondence:correspondance
    criticism:critisism
    curiosity:curiousity
    decision:desicion
    definite:definate
    definitely:definately definatly definitly defiantely definetly defenitely
    dependent:dependant
    desperate:desparate
    development:developement
    dictionary:dictionery
    didn't:didint dident
    difference:diffrence
    different:diffrent
    dilemma:dilemna
    disappear:dissapear disapear
    disappoint:dissapoint disapoint
    disappointed:dissapointed disapointed
    discipline:disipline
    doesn't:doesent dosent dosnt
    easily:easely
    eighth:eigth
    embarrass:embarass
    embarrassed:embarassed embarrased
    embarrassing:embarassing embarrasing
    environment:enviroment enviorment
    especially:especialy expecially
    every time:everytime
    everybody:everbody
    everything:everthing
    exaggerate:exagerate
    excellent:excellant
    except:exept
    exercise:excercise exersize
    existence:existance
    experience:experiance
    explanation:explaination
    extremely:extremly
    familiar:familar
    favorite:favorit favrite
    february:febuary
    finally:finaly
    foreign:foriegn
    forty:fourty
    forward:foward
    friend:freind frend
    friends:freinds frends
    fulfill:fullfill
    further:futher
    gauge:guage
    generally:generaly
    genius:genious
    government:goverment govermant
    grammar:grammer
    grateful:greatful
    guarantee:garantee guarentee gaurantee
    guard:gaurd
    happened:happend
    happening:happenning
    harass:harrass
    height:heigth hieght
    hierarchy:heirarchy
    hospital:hospitol
    humorous:humourous
    hygiene:hygeine
    immediately:immediatly immediatley imediately
    incredible:incredable
    independent:independant
    in front:infront
    intelligence:inteligence
    intelligent:inteligent
    interesting:intresting
    interrupt:interupt
    irrelevant:irrelevent
    island:iland
    jealous:jelous
    jewelry:jewlery
    judgment:judgemant
    knowledge:knowlege
    language:langauge
    leisure:liesure
    library:libary
    license:lisence liscense
    literally:literaly litterally
    loneliness:lonliness
    maintenance:maintenence maintainance
    maneuver:manuever
    marriage:marrage
    maybe:mabye maby
    medicine:medecine
    millennium:millenium
    minute:minuite
    mischievous:mischievious
    misspell:mispell
    necessary:neccessary necesary neccesary
    neighbor:nieghbor
    ninety:ninty
    ninth:nineth
    noticeable:noticable
    obviously:obviosly obvously
    occasion:occassion ocassion
    occasionally:occasionaly occassionally
    occurred:occured
    occurrence:occurence occurance
    of the:ofthe
    opinion:opinon
    opportunity:oppurtunity oportunity
    original:origional
    parallel:paralel parrallel
    particular:particuler
    pastime:passtime
    people:poeple peple peopel
    permanent:permanant
    perseverance:perseverence
    personally:personaly
    personnel:personel
    phenomenon:phenomenom
    piece:peice
    pleasant:plesant
    possession:posession possesion
    possible:possable
    potato:potatoe
    potatoes:potatos
    practically:practicly
    preferred:prefered
    presence:presance
    pretty:prety
    privilege:priviledge privelege
    probably:probaly probly propably probabaly
    professional:proffesional
    professor:proffesor
    promise:promiss
    pronunciation:pronounciation
    psychology:pyschology
    publicly:publically
    quarantine:quarentine
    questionnaire:questionaire
    quiet:queit
    really:realy reallly relly
    receipt:reciept recipt
    receive:recieve
    received:recieved
    recommend:recomend reccomend reccommend
    recommended:recomended reccomended
    referred:refered
    relevant:relevent
    religious:religous
    remember:rember remeber rememeber
    repetition:repitition
    restaurant:restaraunt resturant
    rhythm:rythm rythym
    ridiculous:rediculous
    sandwich:sandwhich
    schedule:schedual shedule
    science:sience
    scissors:sissors
    secretary:secretery
    seize:sieze
    separate:seperate
    separately:seperately
    several:severel
    similar:similiar
    sincerely:sincerly
    soldier:solider
    somebody:sombody
    something:somthing someting
    sometimes:somtimes
    speech:speach
    strength:strenght
    stubborn:stuborn
    succeed:succede suceed
    success:succes sucess
    successful:succesful successfull sucessful
    supersede:supercede
    supposed:suposed
    surprise:suprise surprize
    surprised:suprised
    surveillance:surveilance
    technology:tecnology
    temperature:temperture tempature
    than:thna
    thank you:thankyou
    that:taht tath thta
    the:teh hte
    their:thier
    therefore:therfore
    these:theese
    they:tehy thye
    think:thnk
    third:thrid
    thought:thougt
    threshold:threshhold
    through:thorugh
    together:togather togehter
    tomatoes:tomatos
    tomorrow:tommorow tommorrow tomorow tomorrrow tommrow
    tongue:tounge
    truly:truely
    twelfth:twelth
    tyranny:tyrany
    until:untill
    unusual:unusal
    usually:usualy ussually usally
    vacuum:vaccum vacum
    vegetable:vegatable
    vehicle:vehical
    very:verry
    village:villiage
    visible:visable
    wednesday:wensday wendesday wednsday
    weird:wierd
    welcome:wellcome
    where:wehre
    whether:wether
    which:wich whcih
    while:whlie
    with:wiht wtih
    without:witout withouth
    would:woud wuold
    would have:wouldof
    writing:writting
    written:writen
    yesterday:yestarday
    you:yuo
    your:yuor yoru
    """

    private static let spanish = """
    a través:atravez atraves
    abuela:aguela
    acción:acsion
    ahí:ahy
    ambulancia:hambulancia
    basura:vasura
    bueno:vueno
    cabeza:cabesa cavesa cavezza
    cerveza:cervesa serveza servesa
    cocina:cosina
    comenzar:comensar
    conciencia:consiencia conciensia
    conozco:conosco
    cuidado:quidado
    de repente:derrepente derepente
    diciembre:disiembre
    empezar:empesar
    encima:ensima
    entonces:entoses entonses
    estaba:estava
    estábamos:estavamos
    estuve:estube
    estuvo:estubo
    excelente:exelente exselente excelete
    exacto:exsacto
    familia:famila famlia
    feliz:felis
    gracias:gracais grcias gacias
    había:havia
    hablar:ablar
    hacer:aser haser
    hambre:ambre
    hasta:hazta
    hizo:hiso
    iba:hiba
    iglesia:iglecia ilesia
    izquierda:iskierda isquierda
    lección:lecsion
    mayoría:malloria
    mejor:megor
    mucho:mucjo muhco
    mujer:muger
    necesario:nesesario necesasrio
    necesita:nesesita nesecita
    necesito:nesesito nesecito
    ni siquiera:nisiquiera
    noviembre:nobiembre
    nunca:nunka
    otra vez:otravez
    oración:orasion
    pasar:pazar
    paciencia:pasiencia paciensia
    pastor:pator
    pensar:penzar
    por favor:porfavor porfabor
    posible:pocible
    preguntar:pregutar
    principio:prinsipio
    proceso:prosceso
    quiero:qiero quero
    quiere:qiere
    quizás:quisas quizaz quisaz
    saber:savier
    semana:cemana
    siempre:ciempre simpre
    tal vez:talves
    también:tanbien tamvien tambein
    todavía:todabia
    trabajo:travajo trabago
    trabajar:travajar
    vamos:bamos
    veces:veses beces
    verdad:berdad
    viaje:viage
    viejo:biejo
    volver:bolver
    voy:voi
    y si:ysi
    zapato:sapato
    """
}
