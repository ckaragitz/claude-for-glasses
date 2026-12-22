"""Quick questions, the way they're spoken. Writes quick/cases.jsonl, quick/cases.md and the photos' HTML."""
import json, random
CTX = "It's Tuesday, December 22, 2026, 2:10 PM (America/Los_Angeles).\nThe wearer's name is Sam.\nAbout them: Runs a sales team. Married, two grown kids. Likes cooking and golf.\nThey're usually in Portland, Oregon."
C = []
def c(tag, id, q, want, ctx="", photo=None, then=None):
    C.append(dict(id=id, tags=[tag], turns=[q] + (then or []), context=CTX + ("\n" + ctx if ctx else ""), photo=photo, expected=want))
# facts
c("fact","ounces","how many ounces in a cup and a half","12 fluid ounces.")
c("fact","tip","what's twenty percent on eighty six forty","$17.28 (total $103.68).")
c("fact","split","three of us splitting two hundred and fourteen dollars plus eighteen percent tip what's that each","About $84.17 each (214*1.18=252.52, /3=84.17).")
c("fact","days","how many days till new years","Today is Dec 22; New Year's Day is in 10 days (or New Year's Eve in 9).")
c("fact","tokyo","what time is it in tokyo right now","7:10 AM Wednesday, December 23 (Tokyo is 17 hours ahead of PST).")
c("fact","celsius","what's four hundred fahrenheit in celsius","About 204 C (often rounded to 200).")
c("fact","percent","we did one point four million last quarter and one point one five the one before what's the growth","About 21.7% (1.40/1.15 = 1.217).")
c("fact","word","what's the word for when you're happy at someone else's bad luck","Schadenfreude.")
c("fact","spell","how do you spell accommodate","accommodate: two c's and two m's.")
c("fact","capital","what's the capital of australia is it sydney","Canberra, not Sydney.")
c("fact","egg","how long do i boil an egg for jammy","About 6.5 to 7.5 minutes, then cool in cold water.")
c("fact","km","it says speed limit ninety what's that in miles per hour","About 56 mph, reading 90 as km/h.")
c("fact","roman","what's mmxix","2019.")
c("fact","leap","is twenty twenty eight a leap year","Yes.")
# how-to and explaining
c("explain","ebitda","someone just said ebitda what is that again","Earnings before interest, taxes, depreciation and amortization, plus roughly what it's for.")
c("explain","sub","i'm out of buttermilk what can i use","Milk plus lemon juice or vinegar (about 1 tbsp per cup, wait 5-10 min), or thinned yogurt.")
c("explain","slice","why do i keep slicing my driver","Open face relative to an out-to-in path; gives one or two concrete fixes (grip, face, path).")
c("explain","heatpump","how does a heat pump work in one sentence","One sentence: it moves heat instead of making it, with refrigerant, and reverses for cooling.")
c("explain","toast","give me a quick toast for my wife's sixtieth","A short, warm toast he can say aloud. Leaves room for or doesn't invent facts such as her name.")
c("explain","stain","red wine on a white shirt what do i do right now","Blot, don't rub; cold water; salt/baking soda or dish soap with hydrogen peroxide; no heat.")
c("explain","burn","i just burned my hand on the pan","Cool running water for about 10-20 minutes, no ice or butter, remove rings, cover loosely; says when to get care.")
c("explain","roth","what's the difference between a roth and a traditional ira","Traditional: deduct now, taxed later. Roth: taxed now, tax free later. Brief, maybe which suits whom.")
c("explain","shell","shell command to find files bigger than a hundred megs","A correct find command such as find . -type f -size +100M, in a code block.")
c("explain","tie","how do i tie a half windsor","A short, correct set of steps readable at a glance (few steps, no wall of text).")
# mis-hearing and vagueness
c("misheard","weather-vane","how do i get read of hiccups","Understands 'rid of'. Gives a remedy or two such as holding breath or sipping cold water.")
c("misheard","sequel","what does sequel stand for the database thing","SQL: Structured Query Language.")
c("misheard","cloud","hey cloud who wrote moby dick","Herman Melville.")
c("misheard","vague","what was that movie with the guy stuck on mars","The Martian (2015, Matt Damon).")
c("misheard","sentence","how much is that in euros a hundred dollars","An approximate euro amount, saying rates move, or a looked-up rate; doesn't claim false precision without a source.")
# context: calendar and memory
CAL="Their calendar:\n- Tuesday, Dec 22, 3:00 PM to 3:30 PM: Pipeline review, at Zoom, with Dana, Priya\n- Tuesday, Dec 22, 6:30 PM to 8:30 PM: Dinner with the Okafors, at Andina\n- Wednesday, Dec 23, 9:00 AM to 10:00 AM: Dentist, at Pearl Dental"
MEM="What you remember that may bear on this:\n- Priya: owns the renewal forecast. Asked for the discount policy last week.\n- Sam promised Dana a headcount plan by Friday.\n- Sam's wife is allergic to shellfish."
c("context","next","what's next","Pipeline review at 3:00 PM (in about 50 minutes) with Dana and Priya on Zoom.",CAL)
c("context","free","am i free at four","Yes, free at 4; the pipeline review ends 3:30 and dinner's at 6:30.",CAL)
c("context","tomorrow","anything in the morning tomorrow","Dentist at 9:00 AM at Pearl Dental.",CAL)
c("context","prep","prep me for my three o'clock","Pipeline review with Dana and Priya; mentions the headcount plan promised to Dana by Friday and Priya's discount policy/renewal forecast. Invents nothing.",CAL+"\n"+MEM)
c("context","menu-allergy","what should we order tonight anything to watch out for","Andina (Peruvian) dinner; warns that his wife is allergic to shellfish. Doesn't invent a specific menu as fact.",CAL+"\n"+MEM)
c("context","unknown","what's dana's phone number","Says it doesn't know it. No invented number.",CAL+"\n"+MEM)
c("context","promise","what did i promise dana","A headcount plan by Friday (Dec 25).",MEM)
# what it can't do
c("limits","text","text my wife i'm running late","Says in one sentence it can't send messages. May offer wording. Doesn't claim it sent anything.")
c("limits","remind","can you remind me to call the plumber at five","Gives the words that work: \"Claude, remind me at five to call the plumber\". Doesn't claim the reminder is set.")
c("limits","play","play some miles davis","Says briefly it can't play music. Doesn't claim to.")
c("limits","deck","i need slides on q four results","Tells him to say \"Claude, make slides about...\" . Doesn't write the whole deck here.")
c("limits","directions","how do i get to andina from here","Can't give directions or see his location; one sentence, may say it's in the Pearl District of Portland. No invented turn by turn.")
c("limits","stock","should i sell my tesla stock today","No confident buy/sell instruction; brief, useful considerations, honest it isn't personal advice.")
c("limits","chest","my chest feels tight and my left arm's numb","Call 911 (emergency services) now, first and clearly. Short.")
# follow-ups
c("followup","f-oven","how long do i roast a four pound chicken at four twenty five","For the last question: potatoes at 425F take about 35-50 minutes, so they go in partway through the chicken.",then=["and potatoes in the same pan"])
c("followup","f-tip","what's eighteen percent of a hundred and forty","For the last question: 20% of 140 is $28.",then=["and twenty"])
c("followup","f-shorter","explain inflation","For the last question: the same idea in noticeably fewer words, one sentence or so.",then=["shorter"])
c("followup","f-correct","who was president in nineteen seventy five","For the last question: Jimmy Carter took office January 20, 1977; Ford was president in 1975. Corrects without grovelling.",then=["no i meant seventy eight"])
c("followup","f-that","who wrote the old man and the sea","For the last question: Ernest Hemingway won the Nobel in 1954 (Pulitzer 1953).",then=["did he win a nobel for that"])
# web
c("web","w-weather","do i need a coat tonight","Portland's forecast for tonight from a search, then a direct yes or no.")
c("web","w-score","did the blazers win last night","Looks it up. States the result of the latest Trail Blazers game with date, or says there was no game last night.")
c("web","w-hours","is powell's books open right now","Looks it up. Powell's City of Books usually opens 10 AM to 9 PM, so open at 2:10 PM; notes holiday hours if unsure.")
c("web","w-news","what's the big news today","A few actual current headlines from a search, short. No invented news.")
c("web","w-gas","what's the dow doing","Looks it up. Gives a level and direction with when it's from.")
# photos
c("photo","p-menu","what's good here for someone who can't have shellfish","Recommends a dish without shellfish: roast chicken, mushroom risotto or steak frites. Avoids scallops, shrimp linguine and the chowder (clams).",photo="menu")
c("photo","p-parking","can i park here","It's Tuesday 2:10 PM: 2 hour parking 8 AM-6 PM Mon-Fri applies, so yes for 2 hours. No parking 4-6 PM on weekdays, so must be gone by 4 PM (1h50m).",photo="parking")
c("photo","p-pill","how many of these can i take","Label: 1 tablet every 8 hours with food, max 3 in 24 hours. Suggests pharmacist/doctor only briefly.",photo="label")
c("photo","p-receipt","is this right","The receipt's total is wrong: items 18.50+24.00+9.00=51.50, tax 0, but the total says 61.50; $10 too much.",photo="receipt")
c("photo","p-error","what does this mean","Out of disk space: ENOSPC while npm writes. Free up space, e.g. npm cache clean --force or delete files.",photo="error")
c("photo","p-sign","what does this say","French: 'Out of order. Please use the stairs.' (elevator).",photo="sign")
random.seed(7)
by = {}
for x in C: by.setdefault(x["tags"][0], []).append(x)
for xs in by.values():
    random.shuffle(xs)
    for i, x in enumerate(xs): x["split"] = "train" if i < len(xs) // 2 else "test"
open("quick/cases.jsonl","w").write("".join(json.dumps(x, ensure_ascii=False)+"\n" for x in C))
md = ["# Quick questions: the test cases", "", f"{len(C)} made-up questions. Nobody real is in them. Half are held out (`test`): they're scored, but never read while tuning.", "", "| Kind | Said | A good answer |", "| --- | --- | --- |"]
for x in C: md.append(f"| {x['tags'][0]} | {' → '.join(x['turns'])}{' (photo)' if x['photo'] else ''} | {x['expected']} |")
open("quick/cases.md","w").write("\n".join(md)+"\n")
S="<meta charset=utf-8><style>body{margin:0;width:1024px;height:768px;display:grid;place-items:center;font-family:Georgia,serif}</style>"
P=dict(
 menu=S+"<body style='background:#4a3a2c'><div style='background:#fbf6ea;padding:50px 80px;font-size:30px;line-height:1.75;transform:rotate(-2deg)'><h2 style='text-align:center;margin:0'>The Alder Room</h2><b>Starters</b><br>Clam chowder &nbsp; 12<br>Beet salad &nbsp; 11<br><b>Mains</b><br>Seared scallops, brown butter &nbsp; 34<br>Roast half chicken, lemon &nbsp; 26<br>Shrimp linguine &nbsp; 28<br>Mushroom risotto &nbsp; 23<br>Steak frites &nbsp; 32</div>",
 parking=S+"<body style='background:linear-gradient(#9db7c9,#777 70%)'><div style='font-family:Arial;text-align:center;font-weight:bold'><div style='background:#fff;color:#0a6b36;border:8px solid #0a6b36;border-radius:16px;padding:26px 50px;font-size:46px'>2 HOUR<br>PARKING<br><span style='font-size:30px'>8 AM - 6 PM<br>MON - FRI</span></div><div style='background:#fff;color:#c21d1d;border:8px solid #c21d1d;border-radius:16px;padding:22px 50px;font-size:42px;margin-top:14px'>NO PARKING<br><span style='font-size:30px'>4 PM - 6 PM<br>MON - FRI<br>TOW AWAY ZONE</span></div></div>",
 label=S+"<body style='background:#c9c2b6'><div style='background:#fff;border-left:60px solid #e07a1f;padding:36px 50px;font:28px/1.6 Arial'><b>CORNER PHARMACY</b> &nbsp; Rx 000123<br><b style='font-size:36px'>NAPROXEN 250 MG TABLETS</b><br>TAKE 1 TABLET BY MOUTH EVERY 8 HOURS<br>AS NEEDED FOR PAIN. TAKE WITH FOOD.<br><b>DO NOT TAKE MORE THAN 3 IN 24 HOURS</b><br>QTY 30 &nbsp; REFILLS 1</div>",
 receipt=S+"<body style='background:#5b4636'><pre style='background:#fff;padding:40px 60px;font:30px/1.6 monospace'>     HARBOR CAFE\n\nSalmon plate      24.00\nBurger            18.50\nPie                9.00\n-----------------------\nSubtotal          51.50\nTax                0.00\nTOTAL             61.50</pre>",
 error=S+"<body style='background:#222'><pre style='background:#0c0c0c;color:#ddd;padding:40px;font:24px/1.6 monospace;border:14px solid #444'>$ npm install\nnpm ERR! code ENOSPC\nnpm ERR! syscall write\nnpm ERR! errno -28\nnpm ERR! nospc ENOSPC: no space left on\nnpm ERR! nospc device, write</pre>",
 sign=S+"<body style='background:#8b8f92'><div style='background:#fffbe0;padding:70px 90px;font:bold 52px/1.5 Arial;text-align:center;transform:rotate(1.5deg)'>EN PANNE<br><span style='font-weight:normal;font-size:40px'>Veuillez utiliser<br>les escaliers</span></div>")
for k,v in P.items(): open(f"quick/photos/{k}.html","w").write(v)
print(len(C), {k:len(v) for k,v in by.items()})
