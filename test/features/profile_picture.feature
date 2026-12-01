@async @database @conn
Feature: Profile Picture Management
  As a logged-in user
  I want to upload and manage my profile picture
  So that other users can recognize me on the platform

  Background:
    Given the following users exist:
      | email                             | role | display_name |
      | alice+profile-picture@example.com | user | Alice User   |
    And I am signed in as "alice+profile-picture@example.com"

  Scenario: Viewing profile picture section
    When I visit "/profile"
    Then I should see "Profile picture"
    And I should see "JPG, PNG, or WebP"
    And I should see "Upload a photo"

  Scenario: Profile shows fallback avatar when no picture is uploaded
    When I visit "/profile"
    Then I should see the avatar fallback showing initials

  Scenario: Corrupt profile picture content shows a clear error
    When I visit "/profile"
    And I upload "test/fixtures/corrupt_image.jpg" to "Upload a photo"
    Then I should see "That file could not be read as an image"

  Scenario Outline: A profile picture that cannot be kept is refused with the reason
    When I visit "/profile"
    And I upload "<picture>" to "Upload a photo"
    Then I should see "<reason>"

    Examples:
      | picture                                | reason                                                                    |
      | test/fixtures/wrong_length.webp        | That file could not be read as an image.                                  |
      | test/fixtures/cut_short.jpg            | That file could not be read as an image.                                  |
      | test/fixtures/too_wide.png             | Choose a picture at most 16383 pixels wide or tall.                       |
      | test/fixtures/too_many_pixels.png      | That picture is too big. Choose one with 50 megapixels or fewer in total. |
      | test/fixtures/too_many_frames.webp     | That animation is too long. Choose one with 300 frames or fewer.          |
      | test/fixtures/detailed_progression.jpg | That JPEG has too many scans. Save it as a standard JPEG and try again.   |

  Scenario: User can see remove button only when they have a profile picture
    When I visit "/profile"
    Then I should not see "Remove"

  Scenario: Viewing the profile picture card structure
    When I visit "/profile"
    Then I should see "Profile"
    And I should see "Profile picture"
    And I should see "Account information"
    And I should see "Display name"

  Scenario: Profile picture appears in navbar when user has one
    Given a public group "Avatar Group" exists with owner "alice+profile-picture@example.com"
    And the following profile pictures exist:
      | user_email                        | storage_path                               |
      | alice+profile-picture@example.com | /uploads/profile_pictures/alice/avatar.jpg |
    When I visit the locations page for "Avatar Group"
    Then I should see the navbar avatar with image

  Scenario: Navbar shows initials when user has no profile picture
    Given a public group "Initials Group" exists with owner "alice+profile-picture@example.com"
    When I visit the locations page for "Initials Group"
    Then I should see the navbar avatar with initials "AU"

  Scenario: Member section shows member initials on the group page
    Given the following groups exist:
      | name                  | slug                  | owner_email                       | visibility |
      | Profile Picture Group | profile-picture-group | alice+profile-picture@example.com | public     |
    And I am signed in as "alice+profile-picture@example.com"
    When I visit "/groups/profile-picture-group"
    Then I should see the member tile with initials "AU"

  Scenario: Profile picture appears for huddl creator
    Given the following groups exist:
      | name                  | slug                  | owner_email                       | visibility |
      | Profile Picture Group | profile-picture-group | alice+profile-picture@example.com | public     |
    And a huddl "Test Huddl" exists in "Profile Picture Group" created by "alice+profile-picture@example.com"
    And the following profile pictures exist:
      | user_email                        | storage_path                               |
      | alice+profile-picture@example.com | /uploads/profile_pictures/alice/avatar.jpg |
    When I visit the huddl "Test Huddl" page
    Then I should see the creator avatar with image

  Scenario: Avatar shows initials after profile picture is removed
    Given the following groups exist:
      | name                  | slug                  | owner_email                       | visibility |
      | Profile Picture Group | profile-picture-group | alice+profile-picture@example.com | public     |
    And a huddl "Test Huddl" exists in "Profile Picture Group" created by "alice+profile-picture@example.com"
    And the following profile pictures exist:
      | user_email                        | storage_path                               |
      | alice+profile-picture@example.com | /uploads/profile_pictures/alice/avatar.jpg |
    When I visit "/profile"
    And I click "Remove"
    Then I should see "Remove your profile picture?"
    And I should see "initials will appear instead"
    When I click "Remove picture"
    Then I should see "Profile picture removed"
    And I should see the avatar fallback showing initials
    And I should see the navbar avatar with initials "AU"
    When I visit the huddl "Test Huddl" page
    Then I should see the creator avatar with initials "AU"

  Scenario: Canceling profile picture removal preserves the picture
    Given the following profile pictures exist:
      | user_email                        | storage_path                               |
      | alice+profile-picture@example.com | /uploads/profile_pictures/alice/avatar.jpg |
    When I visit "/profile"
    And I click "Remove"
    Then I should see "Remove your profile picture?"
    When I click "Keep picture"
    Then I should not see "Remove your profile picture?"
    And I should see the profile avatar with an image

  Scenario: Removing profile picture shows initials not previous picture
    Given the following profile pictures exist:
      | user_email                        | storage_path                              |
      | alice+profile-picture@example.com | /uploads/profile_pictures/alice/first.jpg |
    And the following profile pictures exist:
      | user_email                        | storage_path                               |
      | alice+profile-picture@example.com | /uploads/profile_pictures/alice/second.jpg |
    When I visit "/profile"
    And I click "Remove"
    Then I should see "Remove your profile picture?"
    When I click "Remove picture"
    Then I should see "Profile picture removed"
    And I should see the avatar fallback showing initials
