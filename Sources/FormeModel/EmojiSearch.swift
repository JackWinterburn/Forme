/// Finds an emoji by its name in English. A few hundred that people use, the commonest first; the keyboard has the rest.
public struct EmojiMatch: Hashable, Sendable {
    public var emoji: String
    public var name: String
}

public enum EmojiSearch {
    /// The best first. With nothing typed, the whole list in its own order.
    public static func matches(_ typed: String, limit: Int = 40) -> [EmojiMatch] {
        let typed = typed.lowercased().replacing("_", with: " ")
        guard !typed.isEmpty else { return list.prefix(limit).map(\.match) }
        var ranks: [[EmojiMatch]] = Array(repeating: [], count: 4)
        for entry in list { if let rank = entry.rank(typed) { ranks[rank].append(entry.match) } }
        return Array(ranks.joined().prefix(limit))
    }

    /// The one with exactly this name, as when it's typed with a colon at both ends.
    public static func named(_ typed: String) -> EmojiMatch? {
        let typed = typed.lowercased().replacing("_", with: " ")
        return (list.first { $0.name == typed } ?? list.first { $0.others.contains(typed) })?.match
    }

    private struct Entry {
        var match: EmojiMatch, name: String, others: [String]

        /// 0 for its name, 1 for the start of that, 2 for the start of a word in it, and 3 for something else it's known by.
        func rank(_ typed: String) -> Int? {
            if name == typed || others.contains(typed) { return 0 }
            if name.hasPrefix(typed) { return 1 }
            if name.contains(" " + typed) { return 2 }
            return others.contains { $0.hasPrefix(typed) } ? 3 : nil
        }
    }

    private static let list: [Entry] = words.split(separator: "\n").map { line in
        let parts = line.split(separator: " ", maxSplits: 1), names = parts[1].split(separator: ",").map(String.init)
        return Entry(match: EmojiMatch(emoji: String(parts[0]), name: names[0].prefix(1).uppercased() + names[0].dropFirst()), name: names[0], others: Array(names.dropFirst()))
    }

    /// The emoji, its name, then other words for it.
    private static let words = """
    😀 grinning face,smile,happy
    😂 tears of joy,joy,laugh,lol,funny
    ❤️ red heart,heart,love
    👍 thumbs up,like,yes,ok,+1
    ✅ tick,check,done,yes,white check mark
    🎉 party popper,tada,celebrate,congratulations,hooray
    🔥 fire,hot,lit,flame
    ⭐️ star,favourite,favorite
    💡 light bulb,bulb,idea,tip
    ⚠️ warning,caution,careful,danger
    🙏 folded hands,pray,please,thanks,thank you
    👀 eyes,look,see,watch
    🚀 rocket,launch,ship,space
    💯 hundred,100,perfect,full marks
    📌 pin,pushpin,important
    📝 memo,note,write,pencil
    ❌ cross,x,no,wrong,cancel
    ❓ question mark,question,help,what
    ❗️ exclamation mark,exclamation,important
    😊 smiling face,blush,smile,happy,pleased
    😃 big smile,smiley,happy
    😄 laughing eyes,smile,happy
    😁 beaming face,grin
    😆 squinting laugh,laughing,haha
    😅 nervous laugh,sweat smile,phew
    🤣 rolling on the floor,rofl,laugh
    🙂 slight smile,fine
    🙃 upside down face,silly,sarcasm
    😉 wink,winking face
    😍 heart eyes,love,adore
    🥰 smiling with hearts,love,adore
    😘 blowing a kiss,kiss
    😋 yum,tasty,delicious
    😛 tongue out,playful
    😜 winking tongue,crazy,joking
    🤪 zany face,crazy,goofy
    🤗 hug,hugging face
    🤔 thinking face,think,hmm,wonder
    🤨 raised eyebrow,sceptical,suspicious
    😐 neutral face,meh
    🙄 rolling eyes,eye roll,whatever
    😏 smirk
    😬 grimace,awkward,yikes
    😌 relieved,calm
    😔 pensive,sad
    😴 sleeping face,sleep,tired,zzz
    😷 face mask,ill,sick
    🤒 thermometer face,ill,sick,fever
    🤢 nauseated face,sick,disgusted
    🤯 mind blown,exploding head,wow
    🥳 partying face,party,birthday,celebrate
    😎 sunglasses,cool
    🤓 nerd,geek
    😕 confused
    😟 worried
    🙁 frown,sad
    😮 surprised,wow,open mouth
    😳 flushed,embarrassed
    🥺 pleading face,please,puppy eyes
    😢 crying face,cry,sad,tear
    😭 sobbing,cry,sad
    😱 screaming face,scream,scared
    😤 huffing,frustrated
    😡 angry face,angry,mad
    😈 smiling devil,devil,mischief
    💀 skull,dead,death
    👻 ghost,halloween,boo
    👽 alien,ufo
    🤖 robot,bot,ai
    💩 poo,poop
    🧡 orange heart
    💛 yellow heart
    💚 green heart
    💙 blue heart
    💜 purple heart
    🖤 black heart
    🤍 white heart
    💔 broken heart,heartbreak
    💕 two hearts,love
    💥 collision,boom,bang,explosion
    💤 snoring,snore,zzz
    💬 speech bubble,comment,chat,message
    💭 thought bubble,thinking
    👋 waving hand,wave,hello,hi,bye
    👌 ok hand,okay,perfect
    ✌️ victory hand,peace
    🤞 fingers crossed,luck,hope
    🤘 rock on,horns,metal
    👈 pointing left
    👉 pointing right
    👆 pointing up
    👇 pointing down
    👎 thumbs down,dislike,no,-1
    👊 fist bump,punch
    👏 clapping hands,clap,applause,bravo
    🙌 raised hands,hooray,praise
    🤝 handshake,deal,agree
    💪 flexed biceps,strong,muscle,strength
    ✍️ writing hand,write
    🧠 brain,mind,smart
    👂 ear,listen,hear
    🦷 tooth,dentist
    👶 baby
    👦 boy
    👧 girl
    👨 man
    👩 woman
    👴 old man,grandfather
    👵 old woman,grandmother
    🤷 shrug,dunno
    🤦 facepalm
    🙋 raising hand,question
    🧑‍💻 technologist,developer,programmer,coder
    🧑‍🏫 teacher,lecturer
    🧑‍🎓 student,graduate
    🧑‍🔬 scientist,lab
    🧑‍⚕️ health worker,doctor,nurse
    👥 people,group,team
    👪 family
    🏃 running,run,runner
    🚶 walking,walk
    💃 dancing,dance
    🐶 dog,puppy,pet
    🐱 cat,kitten,pet
    🐭 mouse
    🐰 rabbit,bunny
    🦊 fox
    🐻 bear
    🐼 panda
    🐯 tiger
    🦁 lion
    🐮 cow
    🐷 pig
    🐸 frog
    🐵 monkey
    🐔 chicken,hen
    🐧 penguin
    🐦 bird
    🦅 eagle
    🦉 owl
    🐺 wolf
    🐴 horse
    🦄 unicorn
    🐝 bee,honey
    🐛 bug,caterpillar,insect
    🦋 butterfly
    🐌 snail,slow
    🐞 ladybird,ladybug,beetle
    🕷️ spider
    🐢 turtle,tortoise,slow
    🐍 snake,python
    🐙 octopus
    🐠 fish
    🐬 dolphin
    🐳 whale
    🦈 shark
    🐘 elephant
    🌵 cactus
    🎄 christmas tree,xmas
    🌲 evergreen tree,pine
    🌳 tree
    🌴 palm tree,holiday
    🌱 seedling,plant,grow,sprout
    🌿 herb,plant
    🍀 four leaf clover,luck
    🍁 maple leaf,autumn
    🍂 fallen leaves,autumn,fall
    🍄 mushroom
    💐 bouquet,flowers
    🌷 tulip,flower
    🌹 rose,flower
    🌻 sunflower,flower
    🌸 cherry blossom,flower,spring
    🌍 globe,earth,world,planet
    🌙 moon,night
    ☀️ sun,sunny,weather
    ⛅️ partly cloudy,weather
    ☁️ cloud,weather
    🌧️ rain,weather
    ⛈️ thunderstorm,storm,weather
    ⚡️ lightning,zap,bolt,electric,fast
    ❄️ snowflake,snow,cold,winter
    ⛄️ snowman,winter
    🌈 rainbow
    🌊 wave,sea,water,ocean
    💧 droplet,water,drop
    ☔️ umbrella,rain
    ✨ sparkles,shiny,new,magic
    🌟 glowing star
    🍎 apple,fruit
    🍌 banana,fruit
    🍊 orange,tangerine,fruit
    🍋 lemon,fruit
    🍉 watermelon,fruit
    🍇 grapes,fruit
    🍓 strawberry,fruit
    🍒 cherries,fruit
    🍑 peach,fruit
    🍍 pineapple,fruit
    🥑 avocado
    🍅 tomato
    🥕 carrot
    🌽 corn,maize
    🌶️ chilli,pepper,spicy,hot
    🥦 broccoli
    🍞 bread,loaf
    🧀 cheese
    🥚 egg
    🥐 croissant
    🥗 salad,healthy
    🍔 burger,hamburger
    🍟 chips,fries
    🍕 pizza
    🌮 taco
    🍜 noodles,ramen
    🍝 spaghetti,pasta
    🍣 sushi
    🍚 rice
    🍦 ice cream
    🍩 doughnut,donut
    🍪 biscuit,cookie
    🎂 birthday cake,cake,birthday
    🍰 slice of cake,cake
    🍫 chocolate
    🍿 popcorn,film,movie
    ☕️ coffee,tea,hot drink,break
    🍵 green tea,tea
    🥤 drink,juice
    🍺 beer,pint
    🍷 wine
    🥂 clinking glasses,cheers,champagne
    🍽️ plate,dinner,meal,restaurant
    ⚽️ football,soccer,ball
    🏀 basketball
    🏈 american football
    🎾 tennis
    🏏 cricket
    🏓 table tennis,ping pong
    🏊 swimming,swim
    🚴 cycling,cyclist
    🏋️ weightlifting,gym
    🧘 yoga,meditation
    🏆 trophy,win,prize,winner
    🥇 gold medal,first,winner
    🥈 silver medal,second
    🥉 bronze medal,third
    🎯 bullseye,target,goal,dart
    🎮 video game,game,controller
    🎲 dice,game,random
    🧩 jigsaw,puzzle
    🎨 palette,art,paint
    🎭 theatre,drama
    🎬 clapper board,film,movie,action
    🎤 microphone,sing,karaoke
    🎧 headphones,music,listen
    🎵 musical note,music,song
    🎸 guitar
    🎹 piano
    🥁 drum
    🎻 violin
    🚗 car,drive
    🚕 taxi
    🚌 bus
    🚑 ambulance
    🚒 fire engine
    🚓 police car
    🚚 lorry,truck,delivery
    🚲 bicycle,bike
    🏍️ motorbike,motorcycle
    🚆 train
    🚇 underground,metro,tube,subway
    ✈️ aeroplane,plane,airplane,flight,travel
    🚁 helicopter
    ⛵️ sailing boat,boat,sail
    🚢 ship,cruise
    ⚓️ anchor
    🚦 traffic light
    🚧 construction,roadworks,wip,work in progress
    🗺️ map,world map
    🧭 compass,direction
    🏠 house,home
    🏢 office,building,work
    🏥 hospital
    🏫 school
    🏦 bank
    🏨 hotel
    ⛪️ church
    🏰 castle
    🏖️ beach,holiday
    🏕️ camping,tent
    ⛰️ mountain
    🌋 volcano
    🌅 sunrise,morning
    🌃 night,city
    🎁 present,gift
    🎈 balloon,party
    🎃 pumpkin,halloween
    🎓 graduation cap,graduate,university,degree
    🎟️ ticket
    ⌚️ watch,time
    📱 phone,mobile,iphone
    💻 laptop,computer,mac
    🖥️ desktop computer,screen,monitor
    ⌨️ keyboard,type
    🖨️ printer,print
    💾 floppy disk,save
    📷 camera,photo
    📹 video camera,video
    📺 television,tv
    📻 radio
    🔋 battery,charge
    🔌 plug,electric
    🔦 torch,flashlight
    📖 open book,read,book
    📚 books,library,study,read
    📓 notebook
    📄 page,document,file
    📰 newspaper,news
    🔖 bookmark
    🏷️ label,tag,price
    💰 money bag,money,rich
    💷 pound,money
    💶 euro,money
    💵 dollar,money
    💳 credit card,card,pay
    🧾 receipt,bill
    ✉️ envelope,letter,mail,email
    📧 email,mail
    📦 package,parcel,box,delivery
    📫 letterbox,mailbox,post
    📁 folder,file
    📂 open folder
    📅 calendar,date
    📆 tear off calendar,date,schedule
    📈 chart increasing,up,growth,graph
    📉 chart decreasing,down,graph
    📊 bar chart,graph,statistics
    📋 clipboard,list
    📍 location,place,map pin
    📎 paperclip,attachment
    📏 ruler,measure
    📐 set square,geometry
    ✂️ scissors,cut
    🗑️ bin,trash,delete
    🔒 locked,lock,private,secure
    🔓 unlocked
    🔑 key,password
    🔨 hammer,build,tool
    🛠️ tools,fix,build
    🔧 spanner,wrench,fix
    ⚙️ gear,settings,cog
    🔗 link,chain,url
    🧪 test tube,experiment,science,chemistry
    🔬 microscope,science,biology
    🔭 telescope,astronomy
    🧬 dna,genetics,biology
    ⚛️ atom,physics,science
    🧮 abacus,maths,count
    💊 pill,medicine
    💉 syringe,vaccine,injection
    🩺 stethoscope,doctor
    🛏️ bed,sleep
    🛋️ sofa,couch
    🚿 shower
    🧹 broom,clean
    🧺 basket,laundry
    🛒 trolley,shopping cart,shopping
    👕 t-shirt,shirt,clothes
    👟 trainer,shoe,sneaker
    👓 glasses
    🎒 backpack,rucksack,school bag
    👑 crown,king,queen
    💍 ring,wedding,engagement
    💎 gem,diamond
    🔔 bell,notification,reminder
    🔕 bell off,mute,silent
    📣 megaphone,announcement
    📢 loudspeaker,announcement
    🔍 magnifying glass,search,find
    🕐 clock,time
    ⏰ alarm clock,alarm,wake up
    ⏳ hourglass,wait,time
    ⏱️ stopwatch,timer
    ▶️ play,start
    ⏸️ pause
    🔁 repeat,loop
    🔄 refresh,sync
    ⬆️ up arrow
    ⬇️ down arrow
    ⬅️ left arrow
    ➡️ right arrow
    ➕ plus,add
    ➖ minus,subtract
    ✖️ multiply,times
    ➗ divide
    ♾️ infinity,forever
    ✔️ check mark,correct
    ☑️ ticked box,checkbox
    ⛔️ no entry,forbidden
    🚫 prohibited,no,banned
    🛑 stop sign,stop
    ℹ️ information,info
    🆕 new
    🆘 sos,help
    🔴 red circle
    🟠 orange circle
    🟡 yellow circle
    🟢 green circle
    🔵 blue circle
    🟣 purple circle
    ⚫️ black circle
    ⚪️ white circle
    🟥 red square
    🟩 green square
    🟦 blue square
    ♻️ recycling,recycle
    ☮️ peace symbol,peace
    🏁 chequered flag,finish,race
    🚩 red flag,flag,problem
    🏳️‍🌈 rainbow flag,pride
    🇬🇧 united kingdom,uk,britain
    🇺🇸 united states,usa,america
    🇪🇺 european union,eu,europe
    🇫🇷 france,french
    🇩🇪 germany,german
    🇪🇸 spain,spanish
    🇮🇹 italy,italian
    🇯🇵 japan,japanese
    1️⃣ one,1
    2️⃣ two,2
    3️⃣ three,3
    """
}
