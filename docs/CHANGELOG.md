# Changelog

## 0.5.16 - the trade center opened again at once, reports written in the game

- **The game no longer stops when the trade center is opened again just after it was closed.** In 0.5.15, a player who came back to the zoo and opened the trade center
  again within about three seconds (an animal bought, and not sent to the zoo) had an error in the game's own screen, and the game stopped. The trade center now opens once
  the return to the zoo is over, three seconds later at most in an ordinary zoo.
- **One animal counted twice no longer makes a guest load the zoo.** When a guest's game had two animals under one name, or one without a name yet, its count was not the host's
  while the two lists of animals were the same: nothing was put right, and the whole zoo was asked for. Each name is counted once now, and a copy made twice is taken away.
- **A zoo is no longer sent again because of capital letters.** The game can give one object two spellings, "Plant_Foxglove_Small_01" in one game and "plant_foxglove_small_01" in
  the other. The mod took them for two objects: one or two parts of many ready-made buildings had no number in the other game, were made again at each comparison, and after the third time
  the whole zoo was loaded. Names are now compared without their capitals (issue 23).
- **An empty cash box no longer makes the zoos differ.** When the cash of one game did not cover what another player had just built, that game refused it, could not take it away elsewhere
  either (that costs money too), and the whole zoo was loaded. What a player has built is now made in every game; the shared cash goes below zero by that amount if it must.
- **Report a problem opens in the game.** The button of the MPZoo panel now shows its window over the zoo: write what happened, agree, send, and the game says when the report has
  left. The launcher sends it in the background and no longer has to be looked for behind the game. If it is closed, the report waits and leaves as soon as MPZoo.exe is opened.
- **Everything sent in a report is anonymised.** The players' names and the zoo's name used to stay in the logs: "Player 1", "Player 2" stand in their place now, in the logs and in
  the message, and the texts of signs are taken out. IP addresses, Steam IDs, account names and the chat were taken out already. Both windows say so.

## 0.5.15 - only the player who needs the zoo loads it

Most of this version was written by [GMoon777](https://github.com/GMoon777) (pull requests 10 to 19).

- **Only the player who needs the zoo loads it, and the others play on.** Until now each load was one for every guest, with the game paused: somebody joining or coming back,
  a guest's click on Resynchronise, one guest whose zoo was found different. The zoo goes to that guest alone now. The host's game and the others are not paused, and what they do
  meanwhile is told to that guest once it is there.
  - The game is still paused for everybody when it starts, and when a guest's zoo becomes everybody's.
  - What a guest did and the host's game could not do (a change of the ground, for instance): that guest loads the host's zoo, and is told that this last action is lost.
    Its zoo used to be handed over, and everybody loaded it.
  - A load that fails is tried twice more, then the players are told. A guest that is in the hub gets the zoo when it is back. (GMoon777)
- **A track editor that has stopped closes by itself.** An error inside the game's track editor left it on the screen, with no click, no Escape and no other tool until the
  game was started again. It is closed now, the player is told, and it can be opened again. The error is written in the log. (GMoon777)
- **Fixed: after a trip to the planet hub, a player's game could refuse everything the others built.** That player had left in the middle of a change made by somebody else: it was
  finished while the zoo was already in the background, and stayed half open there for good. The hub now waits for that change, twenty seconds at most, and nothing new is
  begun meanwhile. (GMoon777)
- **Fixed: another player demolished the object you were holding, and your game took nothing more of what the others built until you put the tool down.** Its preview was to be given back
  after the demolition, with a part in it that was gone. The tool is put down now. An action that arrives while you demolish the same object is looked at once more, too. (GMoon777)
- **Fences that differ in one player's zoo are put right in the background**: a panel or a post that is missing, too many, of another kind or
  height, or that stands elsewhere. The players compare their fences every half minute, and the host tells how they look at the places that
  differ. The zoo is only asked for when that did not help. (GMoon777)
- **Two players who change the same fence at the same moment end up with the same fence.** Each game made its own change first and the other one after it: the fences were
  different from then on, or the whole zoo was sent. The host now tells how these places look in its zoo, and the others make them so, without a load. (GMoon777)
  - What somebody else has changed meanwhile is no error any more: what is gone is gone, a post that is missing is made again with its panel, one that somebody has built on stays.
  - A piece of fence that another player takes away does not stay in the hands of the fence tool.
  - After such a moment, what was done before it cannot be undone any more.
- **Fence panels that have lost a post are repaired.** A zoo saved after a fence went wrong could hold panels with no post at one end. Whoever changed a fence joined to one of
  them stopped the game. The host looks for them once a minute and before it sends its zoo to a guest, and makes them again with both posts, for everybody. (GMoon777)
- **Fixed: after a trip to the planet hub, objects could get mixed up: one player moved or demolished an object, and another object went in the other games.** The game gives the number of a
  demolished object to a new one. A player in the hub reads what the others did up to minutes later, and what was said of the old object reached the new one. The two
  are kept apart now, on both sides, whoever was away. (GMoon777)
- **Fixed: an animal taken out of storage could be in the zoo twice.** The host's zoo comes to each guest with what is in its storage, so two
  players could take out the same animal: the host made a second one, or the whole zoo was sent. The host now remembers, for the session, which
  animal stands for which: one stays, where the host has it, and the player who came second is told. (exhibits are as before; GMoon777)
- **Animals brought from the planet hub are shared one by one in more cases**, instead of the whole zoo being sent: those placed more than five minutes after the hub,
  those placed while the game is paused, and those that go back by themselves from storage to their habitat, one or several.
  After such a return, the game itself did not let you place the next animal you bought; the mod puts that right.
- **Fixed: an animal just sent to storage could be lost in another player's game.** The players' lists of animals are compared now and then; one that was on its way to storage at that
  moment looked like an animal that was gone, and that game took it away.
- **A path that another player's game refused, when somebody had built meanwhile, rarely sends the zoo now**: that place is put right in the background.
- **Paths, ground and lakes that differ in one player's zoo are put right in the background**, piece by piece, from the host's. Once nobody has
  built for a few seconds, the host asks each player whether the places that were built on look the same there, and gives again only what is
  missing, takes away what is too much and levels the ground. When that did not help, that player alone
  gets the zoo, and never twice for the same difference. (GMoon777)
- **Fixed: the species and the subject chosen on an information board, and the reach of an education speaker, reach the other players.** They
  stayed in the game of the player who chose them.
- **Career: an undo as a stage ends rarely loads the zoo again.** At the end of some stages (the first levels above all) the game forgets what can
  be undone, each player's game a few seconds apart from the others: a Ctrl+Z in between could send the whole zoo. What was built before is now
  settled for everybody as soon as the first game gets there.

## 0.5.14 - a crash of the hub, blueprints of your own

- **Fixed: a player's game could crash on the way back from the planet hub**, when a zoo had been shared while it was there: the session started
  again on a zoo in the background. It now waits until the player is back in the zoo. (first found and fixed by GMoon777; reported in issue 8)
- **Blueprints you made yourself, and those of the Workshop, reach the other players without a load.** Until now only the game's own blueprints
  did; one of yours sent the whole zoo, or nothing at all. The others need neither the file nor the subscription. One that holds
  paths still sends the zoo.
- **Fixed: the track editor stopped answering** when another player built something while a piece of track was in hand. (problem found by GMoon777)
- **An animal sent from the hub straight to an exhibit no longer sends the zoo**, twice at times.
- **Shoals of fish are made in the other players' games**, like the other animals, with their genes and age.
- **A missing information board is put right alone.** One of them was enough to have the whole zoo sent when an object differed. One that
  shows a picture of yours still needs it.
- The log of each guest tells why a zoo was loaded again. (idea of GMoon777)

## 0.5.13 - a refused construction no longer reloads the zoo

- **A path, fence, hole or blueprint that another player's game refuses** (a slope a little too steep there, a place that is taken) is undone in the game that made it, and its player is told to build it again a little differently. Before, the whole zoo was sent to everybody.
  - What another player built is never undone with it. When somebody built since, or when the same game refuses a third construction within five minutes, the zoo is sent as before.
- A blueprint that failed in the other game was missing there, and nobody was told.
- When two games judge a path differently, the log now holds the ground both of them stand on.

## 0.5.12 - births and purchases without a reload, who is doing what

Much of this version comes from the sessions of three players of [GMoon777](https://github.com/GMoon777), who wrote these fixes and gave
them to MPZoo ([pull request 6](https://github.com/dkdknight/MPZoo/pull/6)). Thank you!

- **A birth, a death or a sale in the host's zoo no longer makes the guests load it again.** Until now each birth sent the whole zoo to every
  guest. Their games now make the new animal themselves: same species, sex, place, name, colours, genes and age. When a game cannot make it,
  the zoo is sent as before. An animal the host keeps in storage reaches the others once it is in a habitat. (idea and search of the genes
  by GMoon777)
- **Animals a guest brings from the hub reach the host, then the others, the same way**, once they are all in their habitat or their exhibit.
  The price is taken once every one of them is there with its genes. An animal still in its crate is waited for. The host may take its time to place its own.
- **An animal that gets out no longer makes a guest load the zoo.** When its copy finds no way out in a guest's game, it stays inside there
  until the host's is caught: both are then in their crate.
- **An object that is not the same in two zoos is put right alone.** One bench that got lost on the way, or that one game refused, made the guest
  load the host's zoo again. Now the guest compares what stands in each square of its zoo with the host's, and only what differs is
  made, moved or taken away. The zoo is sent as before when that does not help: a missing shop or other facility, more than 300 objects,
  an object the game refuses three times. What differs on the ground, in the water or the paths still needs a load.
- **So is the track of a transport ride**: when it is not the same in another player's game, that game is told the whole track and changes only
  the pieces that differ. The zoo is sent as before for a station, or a way in or out, that is missing.
- **Fixed: pieces of a track taken away in one go on both sides of a gap** were refused by the other players' games.
- **Ctrl+Z takes back what you did yourself, not what another player built since.** Objects you placed, moved, painted or removed are put back
  alone, unless another player changed the same ones; money then comes back as for a demolition. When it cannot be done alone (ground, water, paths, rides, shops), MPZoo tells you first,
  and nothing happens: press again to undo the last action, even if it is another player's. (idea of GMoon777)
- **Ctrl+Z of the host on something built before a guest joined** no longer sends the zoo again when only objects are concerned.
- **Births, deaths and sales in the host's exhibits come without a load too**, with the same genes, colours, age and
  lifespan. Colonies have none of those that the game shows: they are made as the game makes them.
- **Fixed: the whole zoo could be sent again, every two and a half minutes, after somebody was hired.** When the staff differs, the guest's
  game now asks for the host's list and puts its own right: who is missing is hired, who is one too many leaves, at no cost. The zoo is only
  sent when that did not help. (GMoon777) Somebody hired again that way is trained up to the level the host's has.
- **Fixed: a path one of the games refused to build was missing there to the end, and nobody was told.** That game now tries once more; if it
  still cannot, the zoo is sent. A blueprint, a shop or an object is tried twice too, and a water pipe waits two seconds for a filter that is not there yet.
- **New: the shop a vendor is assigned to** is sent. (GMoon777)
- **New: the pinned species of the habitats are compared**: a pin lost when a zoo was loaded comes back. (GMoon777)
- **New: a habitat or an exhibit has the same name for everybody**, the host's: each game numbered its own, and "Habitat 1" could be another
  one for another player. (GMoon777)
- **New: the list of players tells how each one is doing**: playing, loading the zoo, in the hub, not answering. When somebody goes, the
  chat says why: left, connection broken, no answer for 45 seconds, loading that took too long. The host also reads who could not join, and
  why, with both versions of MPZoo. (GMoon777)
- **New: Escape closes the MPZoo window or panel**, and nothing else with the same press. (GMoon777)
- **Stop waiting asks for a second click**: it disconnects the players still loading. (GMoon777)
- **Fixed: "Exit to desktop" during a session** left the connections open while the game was closing, and could end on a black screen.
  Everything is stopped first. (GMoon777)
- **Fixed: a setting could reach the wrong object** when two of them stand at the same place (a shop and its stock). (GMoon777)
- **Fixed: a ready-made building could face another way in another player's game**, or have two of its identical parts taken one for the
  other: moving one of them moved the other one there. (GMoon777)
- **Fixed: a fence with a panel that has lost a post** could stop the session without a word, and the zoo was then sent again and again.
  (GMoon777)
- **Fixed: two players who demolish the same thing at the same moment**: the rest of their selection goes all the same, nothing is refused,
  and undone by either of them it comes back for everybody. (idea of GMoon777)
- **Fixed: a game could stop when several objects were copied at once.** (GMoon777)
- **Fixed: a path in a player's hand while another player's path or ground arrived across it** was placed on the ground of before: the ground
  under it was not the same in the two games. It is worked out again before it is placed.
- **A water pipe one game refused no longer sends the zoo**: the guest compares its water network with the host's and changes only what differs.
- A fence another game refuses is tried a second time there, half a second later: somebody may only have been passing.
- **The log tells each time the zoo is sent again, why, and how many times per hour of play**: a problem report now shows what to correct first.
- The button that fills an aquarium and the unlimited conservation credits are shared too. (GMoon777)

## 0.5.11 - reports sent in one click

- **Report a problem sends the report by itself**: a GitHub issue is opened for you, with the logs, no GitHub account needed. It is public,
  and nothing is sent before you agree to it. When the service cannot be reached, the report is finished by hand as before.
- The account name is taken out of Linux and Steam Deck paths too in the logs of a report.
- Nothing else changes in the game since 0.5.10, but every player needs the same version.

## 0.5.10 - Ctrl+Z when two players build at the same moment

- **Fixed: when two players built at the very same moment, the next Ctrl+Z or Ctrl+Y could take back another change in each game**
  (plants there, a brush stroke here), and the zoos differed from then on. Each change now has a name, the same in every game, and an
  undo says which changes it takes back: every game takes back those, whatever their order, without the zoo being sent. A change of
  another player made in the same instant as a Ctrl+Z can go with it, then in every game alike; Ctrl+Y brings both back.
  Tried on two PCs: plants and brush strokes made at the same moment, then undone and done again from each side, the same parts and the
  same ground each time, the zoo never sent. Every player needs this version: it does not play with 0.5.9.
- **Fixed: several pieces of track removed or replaced at once** were never found in the other players' games, and the whole zoo was sent
  again each time.

## 0.5.9 - the window of the visitors for everybody; leaving a co-op game with an object in hand

- **New: the window of the visitors shows the same thing to everybody**: how many, their satisfaction, energy, hunger, thirst,
  toilets and education, what they spend, their thoughts and how many share them, the favourite species and the graphs, as
  well as the thoughts shown for the entrance, a shop, an exhibit or a habitat. They are those of the host's game. The people seen
  walking in the zoo are still each game's own.
- **New: the finances and the sales of the shops are those of the host for everybody**: this season, the seasons before, the whole
  history with its graph, and what each shop sold, earned and cost, in its window and in the list of the facilities; the donation
  boxes, and the seasons an objective about the profit counts, as well.
- **New: the track of a transport ride is built together without the zoo being sent again**: a station placed, pieces added,
  changed and removed, the station made longer, the whole ride moved, turned or demolished, its ways in and out, the colours of
  the track and of the trains, with undo and redo. A track another player is editing closes the track editor of this one first.
- **New: the water network** (the pipes between the lakes and the water filters, and their junctions) is built together. It was
  sent in no version before: only the player who made it had it.
- **New: the roofs of the habitats and their pillars** are sent: laid, changed, moved, removed. A roof was in one game only.
- **New: the gate of a habitat and the way in of an aquarium** are sent as they are, placed, removed or moved; the whole zoo was sent
  again each time one was placed or removed by hand, and one that was moved stood where it was in the other games.
- **Fixed: a fence changed where it stands** (made higher, of another kind, painted, a post pulled up or moved, a whole habitat pulled to another place) was changed for the player
  who did it only. And a fence that closes no habitat is now found in the other games.
- **Fixed: a piece of path demolished together with pieces another game did not have** stayed there, and every path laid in its place
  was refused afterwards.
- **Fixed: an animal that died in the zoo of the host could be made to die again every twenty seconds in the game of a guest.**
- The emergency capture of an animal that got out, asked by one player, is asked for everybody.
- **New: the corners of a path rounded, the path paint brush, and holes cut in a path**, are sent as they are; the zoo was sent
  again each time.
- **New: a transport ride moved in the same selection as plants, scenery or pieces of path** is moved with them in the other
  games, in one step for undo; the zoo was sent again.
- With three players or more, a selection of paths and scenery moved by a guest could move other parts in the game of another
  guest.
- **Transport rides**: the tests of a ride started by one player start for everybody, and its name is shared (neither was sent). Its
  number of trains and their speed no longer send the whole zoo again. Its opening, its ticket price and the loading rules and names
  of its stations now find the ride by its first station.
- **Fixed: a building or a wall placed by another player was lost when the zoo was saved and loaded again.** The game keeps what
  stands on a grid in groups and does not save it otherwise; the group was not sent. It was there on the screen of everybody
  until the zoo was loaded, by a player who joined for example. Present in all the versions until 0.5.8. What was already lost does not come back.
- **Fixed: the game could stop while drawing, now and then, when another player changed a path or a station.** The game
  redraws its paths in the background, and the changes of the others were made at a moment of the frame when it may be reading them.
  They are now made at the same moment as the changes of the game's own tools. Found and compared on two PCs: the same series of changes
  stopped the game within a minute before.
- **Fixed: the game could stop when another player placed a building while the list of the facilities was open.** The game reads that
  list again and again, and stops on a building that is only a preview yet. The list now shows what it had just before
  until the building is there (found and compared on two PCs).
- **Fixed: leaving a co-op game at the very moment an action of another player was being applied** left the preview of that action
  open for ever: no building tool worked any more, and the game stopped when a blueprint was taken in hand (found with two PCs).
  With a plant or another object in hand, the game could even stop at once.
- **Fixed: a player cut off for nothing, and the zoo sent again, after more than 45 seconds of actions waiting.** While a long row
  of actions was applied (what the others did during a load, or during a visit to the hub, on a slow PC), nothing was read
  from the others: they were taken for silent, and the connection was closed. Found with two PCs.
  An action that would never end still closes the connection, after two minutes.
- **Fixed: the zoo was sent again for an animal that died in the zoo of the host, when a guest had many actions waiting.** The list
  of the animals of the host puts that right by itself, but it waited behind these actions, and the whole zoo was asked for
  meanwhile (found and tried again on two PCs).
- Fixed: an exhibit animal taken from storage and put in an exhibit was refused in the other games. A species that lives both in
  exhibits and in habitats can go from one to the other. Found by reading the code; tried without the game only.
- Fixed: an action of another player on a lake, or a terrain stamp, refused by this game could have its preview cancelled twice when the
  session ended just after, which stops the game. Found by reading the code; tried with a pretend undo system only.

## 0.5.8 - crashes when building while another player acts; hour, season and weather for everybody

- **New: the hour, the season and the weather chosen in the panel of the clock are the same for everybody.** The clock of the
  zoo was already shared, but the sun, the light and the look of the season follow what each player chooses in that panel,
  and each game kept its own (seen by hand). Any player can change them, and the panel of the others shows the choice.
- **Fixed: the game stopped when a player took a blueprint or a building in hand while a long series of actions of another
  player was being applied** (seen by hand: the guest, during fifty undos of the host). Every action of another player takes
  the undo system of the game for a moment, up to a second on a slow PC. A tool that asked for its preview then was told
  "nothing yet", and some tools of the game do not expect that answer. The tool now waits and gets its preview once the
  actions leave it room; during a long series that can take a few seconds.
- **Fixed: the same tool could also stop the game when its preview was taken away just after it was made.** Found while
  testing the first fix, with the game's own blueprint tool on one PC: it stopped at the first blueprint before, and 38
  blueprints in a row held after.
- **Fixed: a third stop of the game, when a tool was changed or closed while a series of actions was being applied**: the
  preview of that tool was cancelled twice, by the tool and by the mod. Found with two PCs, replayed on one: it stopped at the second
  tool opened during a series of undos, and 23 in a row held after, with the 4,600 undos and redos all applied.
- **Fixed: nothing more was received after a tool was closed at the very moment its preview was being made again** (found with
  two PCs, the game itself went on). The preview is now closed once it is made.
- Fixed: a tool left while it waited for its preview (deleting a selection, for example) could leave that preview open with
  nobody to close it, and the next tool then got none. Tried with a pretend undo system only.
- **Fixed: Ctrl+Z with nothing left to undo was still sent to the others**, whose game could then go one step further back.
  Ctrl+Z pressed in the middle of an action of another player is now done once everything received is applied, or
  given up after 5 seconds when too much is still waiting.
- Fixed: leaving a co-op game with a building in hand, then closing the tool, could leave its preview open and block the
  building tools until the zoo was loaded again.

## 0.5.7 - lakes cut or joined without a reload

- **New: joining two lakes, or cutting a lake in two, no longer reloads the zoo of the others.** These are the two marks the
  terrain tool shows: between two lakes whose banks are within 4 m, and where a lake was narrowed with the brush that shrinks
  it. The other games find the lakes by where they are filled, make the same change, then compare their list of lakes with
  the sender's: any difference, or a refusal, sends the whole zoo as before. Tried on two PCs with a scripted player, from
  the host and from the guest: the same lakes and the same ground after the join, after the brush that narrows the lake and
  after the cut, each with undo and redo, and the zoo never sent again. Not tried: the mark clicked by hand in the game's own
  tool; three players; a player who has the terrain tool open on that very lake when another cuts or joins it.
- A cut or a join asked while a brush stroke is not finished yet still sends the whole zoo (the steps for undo would not be
  the same in every game).
- **Faster: the brush strokes of another player on a slow PC.** A PC that needs 90 ms to make one edit of the ground finished
  a long stroke seconds after the player who made it. The edits of one stroke that already wait are now made in one change,
  eight at most. Tried in the game on one PC, with messages like those of the tool (a shape and its automatic paint): 40
  edits made in 0.45 s instead of 3.4 s, the same ground at 615 points, one undo for the whole stroke.
  On two PCs, the slower one finished 1.5 s after the player who made a stroke of 80 edits. Edits tied to a lake
  are made one by one as before.
- **Fixed: the guest's game stopped just after the zoo was sent again, with an object in hand** (tried on two PCs). About seven
  loads out of ten did it in our tests. The mod kept objects of the old zoo until its next session started, just after the
  load; they were then destroyed in a zoo that was gone. They are now given back before the zoo is left, by the host too when
  it takes the zoo of a guest back from the hub. Ten loads in a row with a plant in hand: no stop.
- **Fixed: an open tool forgotten when the session starts again.** If another player had just built something, the game kept
  showing the object in hand under a name nobody knew any more, and could receive nothing after that.

## 0.5.6 - paths edited or moved without a reload

- **New: editing a path that exists no longer reloads the zoo of the others**, for four gestures of the path tools: an edge
  moved, an edge cut and pulled out, the end of a path extended, a stretch erased with the brush. The handles of a path do
  not have the same numbers in every game: each game finds its own under the same ray or brush, and does the same. Tried on
  two PCs, from the host and from the guest: the same paths after each gesture, with undo and redo. Still sent as a whole
  zoo: the rounding of corners (no test could make one), the paint brush, the pool tools.
- **New: path chunks moved, turned or copied with a selection no longer reload the zoo of the others**, alone or together
  with scenery. The chunks and the objects of one selection travel in one message and the other games make one change of
  both: it is made whole or refused whole, and one undo takes back both in every game. Tried on two PCs from the host and
  from the guest: moved, turned a quarter, copied, dropped where it stood, moved with three plants; undo and redo.
- **A ride moved with a selection now sends the whole zoo.** Before, the rest of the selection was sent and the ride stayed
  where it was in the other games. (A ride placed or moved alone, and a colour given to a selection, are left as they were.)
- **A safety net for both**: a few frames after such a change, the game that made it sends what its paths and the ground
  under them look like around the place; a game where they came out otherwise says so, and the zoo is shared as before
  (tried on two PCs: two games made different on purpose, the next change is noticed and the zoo is sent).
- **Fixed: while another player held the terrain brush, the simulation of a guest slowed down, then ran faster to catch
  up** (seen by hand). The host's clock was compared with the guest's when it was read, sometimes seconds after it arrived
  behind the edits still to apply. A clock that waited now sets no speed (it still brings the money and the weather); the
  simulation keeps its ordinary speed until a clock read in time says more. In our test (a stroke of 80 edits) the guest's
  speed stayed between 0.96 and 1.01 and its clock within 0.2 s of the host's; before, 0.60 to 1.22 and up to 1.9 s.
  The edits themselves are still applied later than they were made (4.6 s after the last one in that test).

## 0.5.5 - the ground under what the others build

- **Fixed: a path laid over ground that is not flat left the ground as it was in the other games** (tried on two PCs: a
  tunnel through a hill differed at 111 of 123 points, by up to 1.9 m; none now, for a flattened path, a tunnel and a filled
  pit, with undo and redo). What the path tool asks the ground to do (flatten, fill, tunnel) now goes with the path, and the
  other games set their edit up as the path tool does. The same is sent with paths drawn as shapes (not tried).
- **Fixed: a white grid left over the ground of a blueprint placed by another player** (seen by hand). The preview grid of a
  terrain edit is turned off for everything the mod builds, as the game's tools do.
- **New: the water tool no longer reloads the zoo of the others.** Filling a hollow with water, emptying a lake and changing
  the colours of a lake from its panel are now sent to the other games, which do the same. Tried on two PCs, from the host
  and from the guest: the same lakes after each; the colours undone; the emptying undone and redone. Not tried: the undo of
  a filling, two players using the water tool at the same moment.
- **New: terrain stamps no longer reload the zoo of the others** (shapes and reliefs; tried on two PCs both ways, the ground
  the same at every point measured, with undo and redo).
- **Fixed: a building placed on a slope with the "flatten terrain" option off left the ground slightly different in the other
  games**, which flattened as if the option were on (tried on two PCs with a keeper hut: 3 of 123 points differed, by up to
  0.54 m; none now, option on or off, from the host and from the guest, with undo and redo). What the scenery tool asks the
  ground to do now goes with every part placed or moved. Not tried: several buildings placed at once (blueprints already said it).
- **Fixed: painting the ground was not sent**, alone or with a brush that shapes and paints at once. The paint itself cannot
  be read back by a script: what was checked is that the other game makes the same edits, not the colours. A terrain tool
  opened before the mod started has loaded its paint where the mod could not see it: the zoo is sent again for its strokes
  until the tool is opened again (read in the code, not tried).
- **Fixed: one undo took more of a brush stroke away for its author than for the others.** The game marks a step for undo
  now and then along a stroke and when the button is released; the others marked one after every small edit. They now mark
  theirs when the author's game marks its own (tried: 8 edits and one step, one undo, one redo).
- **Fixed: a brush used in or next to water** named the lake by a number that is not the same in every game; the lake is now
  found by its place (tried with one of these brushes, in a lake, from each PC).
- With three players, a brush stroke, a filling and a stamp of a guest are passed on by the host to the other guest (tried
  with a scripted third player: the messages reach it; its ground cannot be looked at).
- Read in the code, not tried: a lake cut in two or joined to another by a brush still goes by the whole zoo; the ground or
  the water another game could not change is no longer kept silent, the zoo is sent again.
- What the entries above say about before (water and stamps by the whole zoo, paint not sent, steps for undo) is read in
  the mod's code, not measured; what is measured is the result now.
- Fences built by another player are set up as the fence tool sets them up (preview mode, water kept aside while a fence
  cuts it): read in the game's scripts, no difference seen before.

## 0.5.4 - a game that received nothing any more

- **Fixed: a game that stopped receiving what the others did, then lost the link every 45 s** (issue 4; replayed on two PCs,
  1 of 2 before, 6 of 6 after). The player had an object in hand and another player placed one object then a group in the same
  moment: the preview of the tool in hand, just given back, was taken away again before it was made, and that never ended.
  The mod now waits for the preview to be made, and no longer waits for ever.

## 0.5.3 (2026-12-23) - an object in hand when the zoo is loaded again

- **Fixed: a guest's game stuck in loading, then stopped** (tried on two PCs). When the zoo was sent again while the guest had an
  object in hand (an open tool of the game), the load never ended in the guest's game, which stopped at the next thing it did. The
  tool is now put down before the load, which waits for it to be closed. Not over: in the same test, a second reload with an
  object in hand still stopped the guest's game after the load (three times out of three). The host's crash of issue 1 is still
  not reproduced.
- **Fixed: a guest loading the zoo again for nothing** (written without the game, to be tried). The watch that compares the two
  zoos took an object placed, undone, placed again every few seconds for a lasting difference: it now counts a difference only
  when nobody did anything in between.
- **Fixed: every habitat blueprint placed made the other players load the zoo again.** The game adds changes of its own after
  such a placement; each game now makes them itself, and they are no longer taken for a change that cannot be described.
- **Fixed: a blueprint placed by another player came without its ground, its paint and its water** (tried on two PCs, both
  ways, with four habitat blueprints and with the game's own tool). The terrain edit of a blueprint is now made as the game's
  tool makes it. After a blueprint the two games compare the ground and the water it left: the zoo is sent again only when
  they differ, or when the other game could not place it.
- **Fixed: a habitat blueprint facing another way in the other game** (seen by hand, then confirmed by hand).
- An undo the other game cannot do (it loaded the zoo again since) now ends with the zoo being shared, instead of leaving the
  two zoos different (confirmed by hand).
- The name of the zoo, typed in the zoo overview, is everybody's.
- Settings of a habitat tried on two PCs, both ways: food grade, contraceptives of a species, thermostat, pinned species.

## 0.5.2 (2026-12-23) - career in co-op

- **Career in co-op** (tried on two PCs: twenty stages of the first level in a row; the medal at the end of a level not tried yet): a career save can be hosted as it is, with its story. The host's
  chapter, stage and objectives are everybody's; an objective that a player finishes on its own screen (look at something, open a
  panel, take a photo) counts for all. Medals, rewards and saves stay the host's: a guest's own career is never touched. In a
  career, only the host brings animals from the hub.
- The difficulty changed in the game's options is everybody's. A conservation project ended or given up from the hub shares that
  player's zoo.
- Animals of the exhibits: a birth or a death is the host's game's alone, and the other zoos catch up (at most every ten minutes).
  Fixed: the name given to an exhibit animal and its sale by one player were refused by the other games (no exhibit animal was
  ever recognised there). A memorial is placed for the same dead animal in every game.
- Fixed: a habitat animal that died in the host's zoo was only taken away in the guests' games, so it was missing from their
  list of dead animals and a memorial for it was refused there. It now dies there too.
- Nothing is sent to the others for an action on no animal at all (an empty selection).
- **Fixed: a freeze after a player joined** (issue 1). When the zoo was sent again while the host had an object in hand, the
  host's game no longer knew its open tool: what the other players did waited for as long as the host's tool stayed still
  (a placement left 38 s without an answer in the report). The crash reported with it could not be reproduced; the log now
  says when the preview of an open tool is taken away for another player's action and when it is given back.
- More careful around loading: the mod's window is no longer handed to the game's interface while a zoo is being loaded or
  left, and after a load the mod waits for the game to be really ready before it touches the animals.

## 0.5.1 (2026-12-22) - escapes and barriers

- **An animal that escapes in the host's zoo escapes in every zoo**, runs where the host's runs, is caught when the host's is caught
  and goes home when the host's does. It stayed in its habitat in the other games. When a game cannot follow (its own keepers hold
  the box, the animal finds no way out), it loads the host's zoo again after a minute.
- **The wear of the barriers is the host's everywhere**, repairs included: each game wore its own.
- Exhibits: opening, species and the temperature linked to the air are shared. Names of the park's zones too.
- Rides: names of the stations and loading rules. Exhibit animals that are sold. (Written, not tried in the game yet.)

## 0.5.0 (2026-12-22) - the same object in every game

- **Moving or changing an object could act on another one in the other games.** The game numbers the parts of a zoo again when it
  loads one that was changed: in our test zoo 3081 of 3154 parts had another number in the guest's game. Both games now pair
  their parts by name and place each time a zoo is sent, and fences are named by where they stand.
- **Several objects at once** (a selection moved or copied, the brush) reach the other players, as one change that one undo takes back.
  They were not sent before.
- A refused player (wrong password, other version, game full) is left 2 seconds to read why before its connection is closed.
- **The clock of a slow PC** (under 15 frames a second) no longer stays 2 seconds behind the host's.
- An action on an object that was just placed waits for the other game to have it, instead of being lost.
- **New: settings of objects** reach the other players, with one undo for the lot: colours (one object, several, a copy), text and
  font of signs, lights, shop fronts, seats, advert targets, animal memorials.
- **New: guided tours, loans, calls to the staff** (vet, mechanic, and calling them off), **marketing campaigns, sandbox options,
  opening hours, uniforms, names** given to habitats and buildings, souvenir displays, exhibit animals (name, contraception,
  moving), boxing and unboxing an animal, removing a carcass.
- **New: diseases follow the host's zoo**, like births and deaths.
- **New: a safety net.** What the mod cannot describe to the others (rails, habitat gates, roof pillars, park zones, wild
  territories) is shared by sending the builder's zoo to everybody once they are done.
- **Two players at the animal market**: while one is bringing animals to the zoo, the others' stay in the hub and they are told so.
  Before, the second player's animals could be lost.
- **Nine players** tested (one real guest and seven scripted ones): the host answers in 0.2 s and keeps its frame rate.
- The conservation rating is the host's. A slider sends about ten values, not hundreds, and is never switched off any more.
- The players are told when Planet Zoo 2 was updated since MPZoo was tested, or when one of them has another version of the game.
- **Report a problem**, in the session panel of the game and in the launcher: the mod's log of every player of the session
  is gathered in a few seconds, the launcher asks what happened, makes one zip and opens a GitHub issue already written.
  Nothing leaves the reporting PC for GitHub before its player clicks.
- Every game cleans its own log before sending it to the player who reports: IP addresses, Steam IDs, the Windows account
  name in paths, the password and the chat are taken out; the launcher cleans everything a second time. The other players
  are told in the chat. `reportshare = false` in `MPZoo\config.lua` keeps a player's log out of the others' reports.
- The logs are sent a part at a time, so the game and the players' actions go on. A player who does not answer, or who
  leaves, is named in the report and does not hold it.
- What the players write in the chat is no longer written in the mod's log.
- **Crash fixed** when a zoo was replaced (a player joining, a synchronisation, animals brought from the hub) while the mod
  was comparing the two zoos: the comparison went on reading a zoo that was being unloaded. It now stops with the session,
  as does every task of the mod.
- **Animals brought from the hub by a guest are no longer lost** when the host's zoo is sent while the guest is still
  placing them: the host waits, tells everybody, and the guest's zoo then becomes the shared one. Animals already placed
  are no longer removed by the comparison meanwhile.
- An animal in a transport box is no longer steered in the other games.
- **Slow PCs keep up**: every message that arrived is now applied in each frame, instead of one. A game running at about 15
  frames a second fell several seconds behind the other players.

## 0.4.1 (2026-12-21)

- Staff work zones: a part built during the game and added to a zone now reaches every game with that game's own id for
  it (it could point at another part, even with two players), the host passes it on to each guest with its ids, and two
  guests can no longer create zones with the same internal name.

## 0.4.0 (2026-12-21) - multiplayer menu in the game

- Main menu: a new **Multiplayer** card opens the multiplayer window, with a player name (the Steam name by default)
  and two tabs. **Host a game**: choose one of your sandbox saves. **Join a game**: type the host's address (the one in
  the clipboard or the last one used is filled in) and an optional password.
- **Lobby**: the host waits there for the guest, sees the address to give, the players and their **ready** state, and
  clicks **Start the game** when everybody is ready; the save is then loaded and sent to the guest. A guest can also join
  a game that is already running.
- **Chat**, in the lobby and in the zoo. In the zoo, the **MPZoo** button opens the session panel (players, connection
  state, chat, resynchronise, invite, leave); new messages show for a few seconds when the panel is closed.
- **Steam invitations**: "Invite Steam friends" opens Steam's invitation window, and friends see "Join Game". The
  invitation carries the host's addresses; the guest's game joins the lobby by itself, also when Steam had to start it.
- The host chooses an optional password in **Host a game** (kept for the next time); a refused guest is told to type
  it in **Join a game**.
- A guest who leaves, or whose host closes the game, goes back to the main menu by itself; the window says why.
- The game's own return to the main menu stops the session first (it could crash the game).
- **Through Steam's network**, as in MPFever: a guest joins with an invitation or the host's `steam:` code, with no address
  and no port to open; the link is carried by Steam (direct when possible, else Valve's relays). The whole game goes
  through it, the zoo included (2.2 MB in about 35 s in our tests).
- **Other game modes**: challenge zoos are hosted as they are, franchise and career zoos as a challenge or a sandbox, as
  the game's own menu offers; the guest's game loads the zoo in the same mode.
- **Up to 9 players** (a host and 8 guests): every guest talks to the host, which answers it and passes each action on to
  the other guests with their own part ids; the chat and the players' list go to everyone, each guest's "ready" counts.
  A full synchronisation (start, a late arrival, a repair) goes to every guest at once. Several guests can come through
  Steam's network at the same time.
- **The game waits for the players who load the zoo**: paused for everyone during a synchronisation, it goes on at the
  same speed once the last guest is ready. A guest whose game crashes or disconnects is no longer waited for, one that
  takes more than 3 minutes is let go (it comes back by itself), and the host can stop waiting; a guest already ready can
  build meanwhile.
- **The hub is open to every player**: a visit no longer reloads anybody (the session waits meanwhile and catches up
  afterwards). Animals brought from the market or the storage are shared: once the buyer has placed them, the host's zoo
  (the host bought them) or the buyer's zoo (a guest did) is loaded by the others once. Moving an animal to a habitat is
  now replicated. The pause menu's "return to the main menu" is told apart from the hub.
- A game started by an accepted Steam invitation joins the host by itself.
- The link ends gracefully: its last frames (end of the game, leaving) always arrive.
- Launcher: a thank-you window with the ways to support the mod (Ko-fi, Discord, GitHub) opens each time the game
  closes; the same links stay at the bottom of the main window.
- Launcher, as in MPFever: it updates itself from the GitHub releases (checked at each start, size and SHA-256 of the
  download verified, `autoupdate=0` or `ask` in `%APPDATA%\MPZoo\launcher.ini`), installs and updates the mod in the
  game by itself, and has one button, **Play Planet Zoo 2**. Hosting and joining are now chosen in the game only.
- The card is added to the menu's interface page by a short script, run through the public API of the JavaScript engine
  shipped with the game (`v8.dll`). No file of the game is modified, and its executable is not touched.
- If the window cannot be added (after a game update, for instance), a simple dialog opens from the **Sandbox** card.

## 0.3.0 (2026-12-21) - first release with a launcher

- Launcher (`MPZoo.exe`): finds the game, installs / uninstalls the mod, host / join / play alone, optional password,
  starts the game through Steam, shows the session's status.
- Joining needs no shared save any more: the host's zoo is saved, sent and loaded by the guest, who only waits on the
  main menu. The same transfer repairs any lasting difference between the two zoos.
- Drift watch: parts, animals and staff are compared every 10 s; births and deaths are decided by the host's game only.
- Replicated: objects, buildings, blueprints, paths (all tools, demolition), barriers, terrain brushes, undo / redo,
  pause and speed, clock, season, weather, money, conservation credits, staff (hire, fire, move, salary, training,
  research, work zones), prices and other settings of facilities / habitats / exhibits, animal actions (name, sale, release,
  quarantine, contraception), rating and reputation, target number of guests.
- Known limits: two players; guests (visitors) are simulated by each game; market and storage are not replicated action
  by action; tested in sandbox mode.
- The guest reconnects by itself after a network cut; a link that stays silent for 45 s is closed and reopened.
