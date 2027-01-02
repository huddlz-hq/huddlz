@async @database @conn @huddlz_by_day
Feature: Finding huddlz by day
  As someone deciding what to do today, tomorrow or this weekend
  I want only the huddlz on those days
  So that I do not read through all the others

  Scenario Outline: Days follow the clock where someone searches
    Given these huddlz are on, by the clock in New York:
      | title            | from             | until            |
      | Friday Breakfast | 2026-09-11 08:00 | 2026-09-11 09:00 |
      | Friday Dinner    | 2026-09-11 18:00 | 2026-09-11 22:00 |
      | Late Show        | 2026-09-11 22:00 | 2026-09-12 01:00 |
      | Midnight Run     | 2026-09-12 00:00 | 2026-09-12 02:00 |
      | Saturday Market  | 2026-09-12 10:00 | 2026-09-12 12:00 |
      | Sunday Picnic    | 2026-09-13 12:00 | 2026-09-13 15:00 |
      | Sunday Film      | 2026-09-13 21:00 | 2026-09-14 00:00 |
      | Monday Coffee    | 2026-09-14 00:00 | 2026-09-14 01:00 |
    When someone in "<zone>" looks for huddlz "<when>" at "<now>"
    Then they find "<huddlz>"

    Examples: Today is what is on now or still to come, and what runs past midnight
      | zone             | now              | when  | huddlz                                   |
      | America/New_York | 2026-09-11 19:00 | today | Friday Dinner, Late Show                 |
      | America/New_York | 2026-09-12 00:00 | today | Late Show, Midnight Run, Saturday Market |
      | America/New_York | 2026-09-12 03:00 | today | Saturday Market                          |
      | America/Denver   | 2026-09-11 19:00 | today | Friday Dinner, Late Show, Midnight Run   |

    Examples: Tomorrow starts at midnight, and a huddl that ends right then is not part of it
      | zone             | now              | when     | huddlz                                   |
      | America/New_York | 2026-09-11 19:00 | tomorrow | Late Show, Midnight Run, Saturday Market |
      | America/New_York | 2026-09-13 13:00 | tomorrow | Monday Coffee                            |
      | America/Denver   | 2026-09-11 19:00 | tomorrow | Saturday Market                          |

    Examples: The weekend is Saturday and Sunday, and the one under way until Sunday is over
      | zone             | now              | when         | huddlz                                                               |
      | America/New_York | 2026-09-11 07:00 | this weekend | Late Show, Midnight Run, Saturday Market, Sunday Picnic, Sunday Film |
      | America/New_York | 2026-09-12 11:00 | this weekend | Saturday Market, Sunday Picnic, Sunday Film                          |
      | America/New_York | 2026-09-13 13:00 | this weekend | Sunday Picnic, Sunday Film                                           |
      | America/New_York | 2026-09-14 00:00 | this weekend |                                                                      |

    Examples: This week still ends on Saturday night
      | zone             | now              | when      | huddlz                                                  |
      | America/New_York | 2026-09-11 19:00 | this week | Friday Dinner, Late Show, Midnight Run, Saturday Market |
      | America/New_York | 2026-09-13 13:00 | this week | Sunday Picnic, Sunday Film, Monday Coffee               |

  Scenario Outline: A day is as long as the clock makes it
    Given these huddlz are on, by the clock in New York:
      | title       | from             | until            |
      | Night Hike  | 2026-03-08 23:30 | 2026-03-08 23:50 |
      | Early Swim  | 2026-03-09 00:15 | 2026-03-09 01:00 |
      | Autumn Fire | 2026-11-01 23:30 | 2026-11-01 23:50 |
      | Frost Walk  | 2026-11-02 00:15 | 2026-11-02 01:00 |
    When someone in "America/New_York" looks for huddlz "<when>" at "<now>"
    Then they find "<huddlz>"

    Examples:
      | now              | when     | huddlz      |
      | 2026-03-08 01:00 | today    | Night Hike  |
      | 2026-03-08 01:00 | tomorrow | Early Swim  |
      | 2026-11-01 00:30 | today    | Autumn Fire |
      | 2026-11-01 00:30 | tomorrow | Frost Walk  |

  Scenario Outline: API clients can ask for a day
    Given "Art Week" started an hour ago and is on for 8 more days
    And "Reunion" starts 30 days from now
    When a client asks "<api>" for huddlz "<when>" in "<zone>"
    Then they find "Art Week"

    Examples:
      | api      | when         | zone             |
      | JSON:API | today        | America/New_York |
      | JSON:API | tomorrow     | Europe/Amsterdam |
      | JSON:API | this weekend | America/Nassau   |
      | GraphQL  | today        | Europe/Amsterdam |
      | GraphQL  | tomorrow     | America/New_York |
      | GraphQL  | this weekend | America/New_York |

  Scenario Outline: A day needs a time zone
    When a client asks "<api>" for huddlz "<when>" in "<zone>"
    Then the client is told the search needs a time zone

    Examples:
      | api      | when         | zone      |
      | JSON:API | today        |           |
      | JSON:API | tomorrow     | Somewhere |
      | JSON:API | this weekend |           |
      | JSON:API | this week    |           |
      | JSON:API | this month   | Somewhere |
      | GraphQL  | today        | Somewhere |
      | GraphQL  | tomorrow     |           |
      | GraphQL  | this weekend | Somewhere |
