@async @database @conn @outside
Feature: Outside
  As someone curious about a town
  I want to see where people there have really met, and what is next
  So that I can find a huddl worth walking to

  Background:
    Given the following users exist:
      | email               | role     | display_name |
      | nora@example.com    | verified | Nora         |
      | sam@example.com     | verified | Sam          |
      | admin@example.com   | admin    | Ada          |
    And a public group "First Coast Coders" meets around St. Augustine

  Scenario: A visitor sees what is coming up and what has been
    Given these huddlz of "First Coast Coders":
      | title           | where                                | starts in days |
      | Morning Cowork  | Pour Mike's, County Road 210         | 3              |
      | Evening Talks   | DOS Coffee & Wine, San Marco Avenue  | -12            |
      | Movie Night     | Boat Drinks over two lines           | -5             |
    When I open Outside
    Then "Morning Cowork" is listed as coming up at "Pour Mike's, County Road 210"
    When I look at the past huddlz
    Then "Evening Talks" is listed as over at "DOS Coffee & Wine, St. Augustine"
    And "Movie Night" is listed as over at "Boat Drinks, St. Augustine"
    When I look at the huddlz coming up
    And I click link "Morning Cowork"
    Then I should see "Morning Cowork" as the page heading

  Scenario: Only what anyone can open is on the map
    Given these huddlz of "First Coast Coders":
      | title           | where                                | starts in days | kept to |
      | Open House      | DOS Coffee & Wine, San Marco Avenue  | 2              | anyone  |
      | Members Dinner  | DOS Coffee & Wine, San Marco Avenue  | 2              | members |
      | Called Off      | DOS Coffee & Wine, San Marco Avenue  | 2              | nobody  |
      | Still a Draft   | DOS Coffee & Wine, San Marco Avenue  | 2              | drafts  |
      | Far Away Hike   | Marfa                                | 2              | anyone  |
    And I am signed in as the owner of "First Coast Coders"
    When I open Outside
    Then "Open House" is listed as coming up at "DOS Coffee & Wine, St. Augustine"
    And I should not see "Members Dinner"
    And I should not see "Called Off"
    And I should not see "Still a Draft"
    And I should not see "Far Away Hike"

  Scenario: An online huddl has no spot in town
    Given "First Coast Coders" has an online huddl titled "Remote Standup"
    When I open Outside
    Then I should see "Nothing is coming up around here yet."
    And I should not see "Remote Standup"

  Scenario: A place with nothing coming up says so
    When I open Outside
    Then I should see "Nothing is coming up around here yet."

  Scenario: Someone signed in finds it in the side menu and says what they think
    Given I am signed in as "nora@example.com"
    When I visit "/discover"
    And I click "Outside" in the sidebar
    And I say I like Outside
    And I say I would change "Let me see my friends walking around"
    Then I should see "Thanks. We read every one of these."
    When I open Outside
    And I change my mind about liking Outside
    Then an administrator sees that Outside has 0 people who like it and 1 who does not
    And the administrator reads "Let me see my friends walking around" from "Nora"

  Scenario: A visitor is pointed to an email instead
    When I open Outside
    Then I can email support about Outside

  Scenario: Only administrators read what people said
    Given "nora@example.com" would change "More benches" about Outside
    And I am signed in as "sam@example.com"
    Then I cannot open what people said about Outside

  Scenario: Visitors find it from the landing page and from Discover
    When I visit "/"
    And I click link "Walk around outside"
    Then I should see "Nothing is coming up around here yet."
    When I visit "/discover"
    And I click link "Outside"
    Then I should see "Nothing is coming up around here yet."

  Scenario: Someone leaves a wave for whoever comes next, and takes it back
    Given these huddlz of "First Coast Coders":
      | title           | where                                | starts in days |
      | Morning Cowork  | Pour Mike's, County Road 210         | 3              |
    And a visitor has Outside open
    And I am signed in as "nora@example.com"
    When I open Outside
    And I wave at "Morning Cowork"
    Then the visitor sees "1 wave" at "Morning Cowork", and not whose it is
    When I take back my wave at "Morning Cowork"
    Then the visitor sees no wave at "Morning Cowork"

  Scenario: An administrator viewing as someone leaves their wave alone
    Given these huddlz of "First Coast Coders":
      | title           | where                                | starts in days |
      | Morning Cowork  | Pour Mike's, County Road 210         | 3              |
    And "nora@example.com" has waved at "Morning Cowork"
    When an administrator viewing as "nora@example.com" tries to take back the wave at "Morning Cowork"
    Then I should see "Couldn't leave that wave. Please try again."
    When a visitor has Outside open
    Then the visitor sees "1 wave" at "Morning Cowork", and not whose it is

  Scenario: Only people with an account leave waves
    Given these huddlz of "First Coast Coders":
      | title           | where                                | starts in days |
      | Morning Cowork  | Pour Mike's, County Road 210         | 3              |
    When I open Outside
    Then I should see "Sign in to leave a wave"
    And I cannot wave at "Morning Cowork"

  Scenario: Someone dresses up, and looks the same next time
    Given I am signed in as "nora@example.com"
    When I open Outside
    And I put on a "Pink" top and wear my hair in a "Bun"
    And I open Outside
    Then I still wear a "Pink" top and my hair in a "Bun"

  Scenario: A new part of the world appears where a huddl is coming up
    Given these huddlz of "First Coast Coders":
      | title           | where                         | starts in days |
      | Stargazing      | Marfa                         | 3              |
      | Morning Cowork  | Pour Mike's, County Road 210  | 3              |
    When huddlz makes the neighborhoods that are missing
    And I open Outside
    And I go to "Marfa" from there
    Then "Stargazing" is listed as coming up at "Marfa, Marfa"
    When an administrator renames the neighborhood "Marfa" to "Old Marfa"
    And I open the area around "Old Marfa"
    Then "Stargazing" is listed as coming up at "Marfa, Old Marfa"
    When an administrator hides the neighborhood "Old Marfa"
    And I open Outside
    Then I should not see "Marfa"

  Scenario: A visitor starts where the most is coming up
    Given these huddlz of "First Coast Coders":
      | title           | where                         | starts in days |
      | Morning Cowork  | Pour Mike's, County Road 210  | -3             |
      | Stargazing      | Marfa                         | 3              |
    When huddlz makes the neighborhoods that are missing
    And I open Outside
    Then "Stargazing" is listed as coming up at "Marfa, Marfa"

  Scenario: An administrator sees whether people prefer it to Discover
    Given people came by on these days:
      | who               | Outside | Discover |
      | nora@example.com  | 3       | 1        |
      | sam@example.com   | 2       | 1        |
      | somebody          | 0       | 1        |
    And "nora@example.com" opened a huddl from Outside and RSVPd to it
    Then an administrator reads "More people prefer Outside"
    And the administrator sees these figures:
      | what                       | Outside | Discover |
      | Visits                     | 5       | 3        |
      | Opened a huddl from there  | 1       | 0        |
      | RSVPd to it                | 1       | 0        |
      | Signed-in people           | 2       | 2        |
      | Came back another day      | 2       | 0        |
